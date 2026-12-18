#!/usr/bin/env bash
# Verificações antes de instalar uma aplicação Node.js + PostgreSQL atrás de nginx.
# Só lê o estado do servidor; não instala nem altera nada.
#
# Uso: bash scripts/preflight.sh --dominio portal.exemplo.org.br [--porta-app 4000] [--min-mb 700]

set -uo pipefail

DOMINIO=""
PORTA_APP=4000
MIN_MB=700

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dominio)   DOMINIO="${2:-}"; shift 2 ;;
    --porta-app) PORTA_APP="${2:-}"; shift 2 ;;
    --min-mb)    MIN_MB="${2:-}"; shift 2 ;;
    -h|--help)   sed -n '2,5p' "$0"; exit 0 ;;
    *) echo "Opção desconhecida: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$DOMINIO" ]]; then
  echo "Informe --dominio." >&2
  exit 2
fi

FALHAS=0
AVISOS=0
ok()    { printf '  [ OK ]  %s\n' "$1"; }
aviso() { printf '  [AVISO] %s\n' "$1"; AVISOS=$((AVISOS + 1)); }
falha() { printf '  [FALHA] %s\n' "$1"; FALHAS=$((FALHAS + 1)); }

SUDO=""
if [[ $EUID -ne 0 ]] && command -v sudo >/dev/null 2>&1; then SUDO="sudo"; fi

echo "Verificação do servidor para $DOMINIO"
echo

echo "Disco"
livre_mb=$(df -Pm / | awk 'NR==2 {print $4}')
uso=$(df -P / | awk 'NR==2 {print $5}')
if (( livre_mb >= MIN_MB )); then
  ok "${livre_mb} MB livres em / (uso ${uso})"
else
  falha "${livre_mb} MB livres em / (uso ${uso}); o mínimo é ${MIN_MB} MB"
  if command -v journalctl >/dev/null 2>&1; then
    echo "          Logs do systemd: $($SUDO journalctl --disk-usage 2>/dev/null | grep -oE '[0-9.]+[KMGT]?B?' | tail -1)"
  fi
  echo "          Cache do apt:    $($SUDO du -sh /var/cache/apt 2>/dev/null | cut -f1)"
fi
echo

echo "Portas"
if command -v ss >/dev/null 2>&1; then
  escutando=$($SUDO ss -tlnpH 2>/dev/null || ss -tlnH)
  for p in 80 443; do
    linha=$(echo "$escutando" | awk -v p=":$p" '$4 ~ p"$"' | head -1)
    if [[ -z "$linha" ]]; then
      ok "porta $p livre"
    elif echo "$linha" | grep -q nginx; then
      ok "porta $p com nginx: a aplicação entra como mais um site"
    elif echo "$linha" | grep -q 'users:'; then
      falha "porta $p ocupada por outro serviço: $(echo "$linha" | grep -oE 'users:\(\("[^"]+' | cut -d'"' -f2)"
    else
      aviso "porta $p ocupada; rode com sudo para ver qual processo"
    fi
  done
  if echo "$escutando" | awk -v p=":$PORTA_APP" '$4 ~ p"$"' | grep -q .; then
    falha "porta $PORTA_APP já em uso; a aplicação precisa dela livre"
  else
    ok "porta $PORTA_APP livre"
  fi
else
  aviso "comando ss não encontrado; portas não verificadas"
fi
echo

echo "Programas"
if command -v node >/dev/null 2>&1; then
  v=$(node -v | sed 's/^v//'); maior=${v%%.*}
  if (( maior >= 20 )); then ok "Node.js $v"; else aviso "Node.js $v: abaixo de 20, será substituído"; fi
else
  aviso "Node.js ausente: será instalado"
fi
if command -v psql >/dev/null 2>&1; then
  v=$(psql --version | awk '{print $3}'); maior=${v%%.*}
  if (( maior >= 14 )); then ok "PostgreSQL $v"; else falha "PostgreSQL $v: a versão mínima é 14"; fi
else
  aviso "PostgreSQL ausente: será instalado"
fi
for prog in nginx certbot; do
  if command -v "$prog" >/dev/null 2>&1; then ok "$prog presente"; else aviso "$prog ausente: será instalado"; fi
done
echo

echo "DNS"
ip_dns=$(getent ahostsv4 "$DOMINIO" 2>/dev/null | awk 'NR==1 {print $1}')
if [[ -z "$ip_dns" ]]; then
  falha "$DOMINIO não resolve; sem DNS o certificado HTTPS não é emitido"
else
  ips_locais=$(hostname -I 2>/dev/null || true)
  ip_publico=$(curl -4 -s --max-time 5 https://ifconfig.me 2>/dev/null || true)
  if [[ " $ips_locais $ip_publico " == *" $ip_dns "* ]]; then
    ok "$DOMINIO aponta para este servidor ($ip_dns)"
  else
    aviso "$DOMINIO aponta para $ip_dns; confira se é o IP público deste servidor"
  fi
fi
echo

echo "nginx"
if [[ -d /etc/nginx ]]; then
  conflito=$($SUDO grep -rlF "$DOMINIO" /etc/nginx/ 2>/dev/null || true)
  if [[ -z "$conflito" ]]; then
    ok "nenhum site do nginx usa $DOMINIO"
  else
    falha "domínio já configurado em: $(echo "$conflito" | tr '\n' ' ')"
  fi
  if [[ ! -f /proc/net/if_inet6 ]]; then
    aviso "servidor sem IPv6: não use 'listen [::]' na configuração do site"
  fi
else
  ok "nginx ainda não instalado"
fi
echo

echo "Resultado: $FALHAS falha(s), $AVISOS aviso(s)"
if (( FALHAS > 0 )); then
  echo "Corrija as falhas antes de instalar."
  exit 1
fi
exit 0
