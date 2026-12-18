# Checklist de implantação

Roteiro usado na validação do portal em servidor de teste, em dezembro de 2026. Serve para qualquer aplicação Node.js + PostgreSQL atrás de nginx num servidor Ubuntu já em uso por outros sistemas.

## Requisitos

| Item | Mínimo | Recomendado em produção |
|---|---|---|
| CPU | 1 vCPU | 2 vCPU |
| Memória | 1 GB livre | 4 GB |
| Disco livre | 700 MB | 10 GB, com folga para logs e backups |
| Node.js | 20 | 20 ou 22 LTS |
| PostgreSQL | 14 | 16 ou superior |
| Sistema | Ubuntu 22.04 / 24.04 ou Debian, com `sudo` | — |

Rede:

- Registro DNS do tipo A apontando o domínio para o IP público do servidor.
- Portas 80 e 443 abertas. A 80 é usada pelo Let's Encrypt para validar o certificado e depois só redireciona para HTTPS.
- Porta 4000 livre, usada só entre o nginx e a aplicação. Não abrir no firewall.
- Saída HTTPS para `login.microsoftonline.com` e `api.powerbi.com`, se o modo Power BI Embedded for usado.

## Antes de instalar

Todos os comandos só leem. O script [`scripts/preflight.sh`](../scripts/preflight.sh) roda essa lista de uma vez.

| Comando | O que conferir |
|---|---|
| `df -h /` | Pelo menos 700 MB livres |
| `sudo ss -tlnp \| grep -E ':(80\|443\|4000) '` | 4000 livre. 80 e 443 com nginx é aceitável (o portal entra como mais um site); com Apache ou outro serviço, ajustar antes |
| `node -v; psql --version; certbot --version` | O que já existe não é reinstalado; Node abaixo de 20 será substituído |
| `getent hosts <domínio>` | Deve devolver o IP deste servidor, senão o certificado não é emitido |
| `sudo grep -rl "<domínio>" /etc/nginx/` | Não deve retornar nada; um site com o mesmo domínio entra em conflito |
| `sudo du -sh /var/cache/apt /var/log; sudo journalctl --disk-usage` | Quanto espaço dá para recuperar |

Se faltar disco: `apt-get clean` remove só os pacotes `.deb` já baixados; `journalctl --vacuum-size=500M` apaga os logs mais antigos do sistema. No teste, os dois liberaram 2,3 GB e o uso caiu de 97% para 83%. Em servidor compartilhado, combinar antes a limpeza de logs com o responsável.

## Depois de instalar

O script [`scripts/verificar.sh`](../scripts/verificar.sh) cobre os itens do servidor.

No servidor:

- [ ] `systemctl status <serviço>` mostra `active (running)`
- [ ] `curl http://127.0.0.1:4000/api/health` responde `{"ok":true}`
- [ ] o endereço HTTPS responde `200`
- [ ] `certbot certificates` lista o domínio, com cerca de 90 dias de validade
- [ ] `http://<domínio>` redireciona para `https://<domínio>`

No navegador:

- [ ] a tela de login abre com cadeado de conexão segura
- [ ] o administrador entra com a senha definida na instalação
- [ ] uma senha errada é recusada
- [ ] o menu mostra as gerências e a área de administração abre
- [ ] um usuário de perfil Colaborador vê só os painéis liberados para ele
- [ ] um painel real abre depois do login Microsoft

## Problemas encontrados no teste

| Sintoma | Causa | Solução |
|---|---|---|
| `E: Repository '.../ondrej/php ...' changed its 'Label' value` e o instalador parou | `apt-get update` falhava por um repositório de outro sistema do servidor | Instalador passou a não depender de `apt-get update`; a T.I. pode avaliar `apt-get update --allow-releaseinfo-change` |
| `permission denied for schema public` ao criar tabelas | No PostgreSQL 15+, só o dono do esquema `public` cria tabelas nele | Transferir banco e esquema para o usuário da aplicação |
| `nginx: [emerg] socket() [::]:80 failed (97: Address family not supported)` | Servidor sem IPv6 com site configurado para IPv6 | Só configurar `listen [::]` se o servidor tiver IPv6 |
| Disco com 97% de uso e 972 MB livres | Logs do systemd acumulados (2,7 GB) | `apt-get clean` e `journalctl --vacuum-size=500M` |
| Login no portal não funciona | Acesso por HTTP; o cookie de sessão é `Secure` | Acessar por HTTPS; se faltar certificado, `certbot --nginx -d <domínio> --redirect` |
| Certificado não emitido no fim da instalação | DNS ainda não apontava para o servidor, ou portas 80/443 fechadas | Corrigir e rodar o certbot de novo |
| Login da Microsoft pedido sem parar dentro do portal | Janela anônima bloqueia os cookies de terceiros do Power BI | Usar janela normal e permitir o pop-up de login |
| `AADSTS900021: Requested tenant identifier ... is not valid` | Painéis de demonstração com link fictício | Esperado com dados de teste; some ao carregar a estrutura real |
| `scp: stat local ...: No such file or directory` | Terminal em outra pasta | `cd` para a pasta do pacote e conferir com `dir` / `ls` antes |
| PowerShell travado com o prompt `>>` | Colado o prompt e mensagens junto com o comando | Ctrl+C e colar só a linha do comando |

## Recomendações para o servidor

- Chave SSH no lugar de senha e `PasswordAuthentication no`.
- Firewall só com 22 (de preferência restrita à rede da T.I.), 80 e 443.
- Atualizações de segurança aplicadas numa janela planejada.
- `fail2ban` contra tentativas repetidas de SSH.
- Backup diário do banco e do `.env` fora do servidor.
- E-mail da T.I. no certbot para receber os avisos de vencimento.
- Base com dados de colaboradores só em servidor sob controle da instituição (LGPD).
