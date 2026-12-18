#!/usr/bin/env bash
# Verificações depois da instalação: serviço, API, HTTPS, certificado e redirecionamento.
#
# Uso: sudo bash scripts/verificar.sh --dominio portal.exemplo.org.br [--servico portal-bi] [--porta-app 4000]

set -uo pipefail

DOMINIO=""
SERVICO="portal-bi"
PORTA_APP=4000

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dominio)   DOMINIO="${2:-}"; shift 2 ;;
    --servico)   SERVICO="${2:-}"; shift 2 ;;
    --porta-app) PORTA_APP="${2:-}"; shift 2 ;;
    -h|--help)   sed -n '2,4p' "$0"; exit 0 ;;
    *) echo "Opção desconhecida: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$DOMINIO" ]]; then
  echo "Informe --dominio." >&2
  exit 2
fi

FALHAS=0
ok()    { printf '  [ OK ]  %s\n' "$1"; }
falha() { printf '  [FALHA] %s\n' "$1"; FALHAS=$((FALHAS + 1)); }

echo "Verificação pós-instalação de $DOMINIO"
echo

estado=$(systemctl is-active "$SERVICO" 2>/dev/null || true)
if [[ "$estado" == "active" ]]; then
  ok "serviço $SERVICO ativo"
else
  falha "serviço $SERVICO: ${estado:-não encontrado} (veja: journalctl -u $SERVICO -n 50)"
fi

saude=$(curl -s --max-time 5 "http://127.0.0.1:${PORTA_APP}/api/health" || true)
if echo "$saude" | grep -q '"ok":true'; then
  ok "API respondendo em 127.0.0.1:${PORTA_APP}"
else
  falha "API não respondeu em /api/health (resposta: ${saude:-vazia})"
fi

codigo=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "https://${DOMINIO}/" || true)
if [[ "$codigo" == "200" ]]; then
  ok "HTTPS responde 200"
else
  falha "HTTPS respondeu ${codigo:-sem resposta}"
fi

destino=$(curl -s -o /dev/null -w '%{redirect_url}' --max-time 10 "http://${DOMINIO}/" || true)
if [[ "$destino" == https://${DOMINIO}* ]]; then
  ok "HTTP redireciona para HTTPS"
else
  falha "HTTP não redireciona para HTTPS (destino: ${destino:-nenhum})"
fi

validade=$(echo | openssl s_client -servername "$DOMINIO" -connect "${DOMINIO}:443" 2>/dev/null \
  | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
if [[ -n "$validade" ]]; then
  dias=$(( ( $(date -d "$validade" +%s) - $(date +%s) ) / 86400 ))
  if (( dias > 14 )); then
    ok "certificado válido por mais $dias dias"
  else
    falha "certificado vence em $dias dias (teste: certbot renew --dry-run)"
  fi
else
  falha "não foi possível ler o certificado de $DOMINIO"
fi

if systemctl list-timers 2>/dev/null | grep -q certbot; then
  ok "renovação automática do certbot agendada"
else
  falha "timer do certbot não encontrado; o certificado não renova sozinho"
fi

echo
if (( FALHAS > 0 )); then
  echo "Resultado: $FALHAS falha(s)."
  exit 1
fi
echo "Resultado: tudo certo. Faça agora as verificações no navegador (docs/checklist-implantacao.md)."
