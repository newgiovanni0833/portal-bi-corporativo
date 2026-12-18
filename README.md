# Portal corporativo de BI com controle de acesso

Portal web que reúne os relatórios Power BI de um grupo de quatro entidades num só endereço, organizados por gerência e coordenação. Cada pessoa entra com o e-mail institucional e vê apenas os painéis liberados para o seu perfil.

> **Estudo de caso.** O código-fonte fica num repositório institucional privado e a base real contém nomes e e-mails de colaboradores. Aqui estão a arquitetura, o modelo de segurança, as decisões de implantação e os scripts de verificação do servidor, sem dados da instituição.

| | |
|---|---|
| **Escala** | 23 gerências e coordenações · 91 painéis · cerca de 460 usuários e 730 permissões importados do Power BI |
| **Stack** | React 18 + Vite + Tailwind CSS · Node.js (Express) · PostgreSQL · nginx + Let's Encrypt · systemd · Ubuntu |
| **Meu papel** | Levantamento dos painéis e acessos, desenho da solução, desenvolvimento, instalador, documentação de implantação e validação em servidor (dez/2026) |

## Problema de negócio

Os 91 painéis estavam distribuídos em vários aplicativos do Power BI, cada um com sua própria lista de acesso. Para abrir um relatório, a pessoa precisava saber em qual aplicativo ele estava.

O portal junta tudo num endereço, organiza o menu pelo organograma e centraliza as permissões com trilha de auditoria. Com o cadastro num lugar só, a revisão periódica de acessos pedida pela governança de dados (LGPD) vira uma consulta.

## Arquitetura

```mermaid
flowchart LR
    U[Navegador] -->|HTTPS 443| N[nginx<br/>TLS Let's Encrypt]
    N -->|127.0.0.1:4000| A[API Node.js<br/>Express]
    A -->|conexão local| D[(PostgreSQL<br/>usuários, permissões,<br/>painéis, auditoria)]
    A -->|arquivos estáticos| F[Interface React]
    U -.->|relatório carregado<br/>direto da Microsoft| P[Power BI Service]
```

O portal decide quem pode abrir cada painel. O conteúdo do relatório vai da Microsoft direto para o navegador e nunca passa pelo servidor. Só as portas 80 e 443 ficam expostas: a aplicação escuta em `127.0.0.1` e o banco aceita apenas conexões locais.

| Decisão | Motivo |
|---|---|
| Um único servidor Linux, sem contêiner | A T.I. da instituição já opera Ubuntu com nginx e PostgreSQL; nada novo para manter |
| SQL direto (`pg`), sem ORM | Esquema pequeno e estável; consultas de permissão ficam legíveis e auditáveis |
| Interface compilada e servida pela própria API | Um serviço só no systemd, um processo para monitorar |
| Usuário de sistema sem privilégios (`portalbi`) | Uma falha na aplicação não dá acesso ao resto do servidor |
| Porta do PostgreSQL lida do servidor | Em servidor compartilhado, o PostgreSQL nem sempre está na 5432 |

## Abertura de um painel

O usuário nunca recebe o link real do relatório. Os links ficam criptografados no banco e cada abertura gera um ticket de uso único.

```mermaid
sequenceDiagram
    participant N as Navegador
    participant API as API do portal
    participant DB as PostgreSQL
    participant PBI as Power BI
    N->>API: GET /paineis (cookie de sessão)
    API->>DB: painéis permitidos ao perfil
    DB-->>API: lista filtrada
    API-->>N: menu por gerência
    N->>API: pedir painel X
    API->>DB: confere permissão e grava ticket (60 s, preso ao usuário)
    API-->>N: ticket
    N->>API: trocar ticket pelo painel
    API->>DB: invalida o ticket e lê o link cifrado
    API-->>N: link decifrado + marca d'água com o e-mail
    N->>PBI: carrega o relatório (login Microsoft)
    API->>DB: registra na auditoria
```

## Modelo de acesso

| Perfil | O que vê |
|---|---|
| Administrador | Todos os painéis e a área de administração (usuários, painéis, estrutura, auditoria) |
| Gerente | Painéis das gerências e coordenações vinculadas, mais os liberados individualmente |
| Coordenador | Painéis das coordenações vinculadas, mais os liberados individualmente |
| Colaborador | Somente os painéis liberados individualmente |

A carga inicial lê o levantamento de acessos dos aplicativos do Power BI e cria usuários e permissões. É idempotente: rodar de novo não duplica nada e não sobrescreve ajustes feitos pela tela de administração. Usuários importados nascem com senha aleatória desconhecida e só entram depois que um administrador define a senha.

## Segurança

| Controle | Implementação |
|---|---|
| Senhas | Hash bcrypt; nenhuma senha em texto no banco ou nos logs |
| Sessão | Cookie `HttpOnly`, `Secure`, `SameSite=Strict`, assinado; 8 h, ou 7 dias com "lembrar de mim" |
| Força bruta | Bloqueio após 10 tentativas erradas em 15 minutos, por IP |
| Revogação | Trocar senha, perfil ou desativar o usuário encerra as sessões dele na hora |
| Links dos relatórios | AES-256-GCM no banco; entregues só por ticket de uso único de 60 s |
| Requisições forjadas | Proteção CSRF, verificação de origem e cabeçalhos de segurança (CSP e outros) |
| Cópia | Marca d'água com o e-mail do usuário, bloqueio de botão direito, atalhos e impressão |
| Cadastro | Só e-mails dos domínios institucionais são aceitos |
| Auditoria | Logins, painéis abertos e alterações administrativas registrados no banco |

A marca d'água e os bloqueios desestimulam a cópia, mas não impedem uma captura de tela. O controle que de fato protege o dado é a permissão no Power BI: no modo atual, o relatório continua exigindo login Microsoft e acesso ao workspace.

## Integração com o Power BI

| Modo | Login Microsoft | Licença por usuário | RLS | Situação |
|---|---|---|---|---|
| Secure embed (link do aplicativo) | sim | Pro ou PPU | sim | em uso |
| Power BI Embedded (aplicativo acessa em nome do usuário) | não | nenhuma; exige capacidade F ou A | sim, pelo e-mail enviado como identidade efetiva | pronto no código, aguardando registro de aplicativo e capacidade no Azure |
| Publicar na web | não | nenhuma | não | descartado para dados internos |

O modo Embedded usa um registro de aplicativo no Entra ID, membro dos workspaces, com as configurações de locatário "Entidades de serviço podem usar APIs do Fabric" e "Inserir conteúdo em aplicativos" liberadas para um grupo de segurança. O segredo do aplicativo vence em até 24 meses, e a data fica na agenda da T.I.

## Implantação

Um único script instala tudo em 2 a 5 minutos e pode ser executado de novo sem perder dados. Ele foi escrito para entrar num servidor já em uso por outros sistemas sem alterar nada deles.

```bash
sudo bash deploy/instalar.sh --dominio portal.exemplo.org.br --admin ti@exemplo.org.br
```

| O que o instalador faz | Por quê |
|---|---|
| Para se houver menos de 700 MB livres | No teste, o disco estava com 97% de uso por logs do systemd |
| Instala só os pacotes que faltam, sem depender de `apt-get update` | Um repositório quebrado de outro sistema do servidor travava a instalação |
| Descobre a porta do PostgreSQL e cria usuário e banco próprios | Não toca em bancos de outros sistemas |
| Transfere o banco e o esquema `public` para o usuário da aplicação | No PostgreSQL 15+, só o dono do esquema cria tabelas nele |
| Gera o `.env` com senhas e chaves aleatórias no servidor | Nenhum segredo viaja no pacote |
| Pede a senha do administrador no terminal | A senha não fica no histórico do shell |
| Cria um site novo no nginx e roda `nginx -t` antes de recarregar | Os outros sites continuam como estavam |
| Só configura IPv6 se o servidor tiver | Evita `Address family not supported` no nginx |
| Emite o certificado com certbot e força HTTPS | O cookie de sessão é `Secure` e não trafega em HTTP |
| Termina testando `/api/health` | A instalação só é dada como feita com a API respondendo |

Validação feita em Ubuntu 22.04 com PostgreSQL 18 e em Ubuntu 24.04 com PostgreSQL 16. O checklist completo, com as verificações antes e depois da instalação e os problemas encontrados no teste, está em [docs/checklist-implantacao.md](docs/checklist-implantacao.md).

### Scripts deste repositório

| Script | O que faz |
|---|---|
| [`scripts/preflight.sh`](scripts/preflight.sh) | Verificações antes da instalação: disco, portas, versões, DNS e conflito de domínio no nginx. Só lê, não altera nada |
| [`scripts/verificar.sh`](scripts/verificar.sh) | Verificações depois da instalação: serviço, API, HTTPS, certificado e redirecionamento |

```bash
bash scripts/preflight.sh --dominio portal.exemplo.org.br
sudo bash scripts/verificar.sh --dominio portal.exemplo.org.br
```

## Operação

- **Backup diário** do banco com `pg_dump`, retenção de 14 dias, junto com uma cópia do `.env`. Sem a chave `URL_ENCRYPTION_KEY` do `.env`, os links dos painéis gravados no banco não podem mais ser lidos: o dump sozinho não restaura o portal.
- **Atualização** com o mesmo comando da instalação. O instalador troca o código, aplica as mudanças de esquema e mantém usuários, permissões e painéis.
- **Remoção** limitada ao que o instalador criou: serviço, site do nginx, banco, usuário de sistema e pasta da aplicação.

## Próximos passos

1. Login com a conta Microsoft (Entra ID), dispensando senhas próprias do portal.
2. Ativar o modo Power BI Embedded para quem não tem licença Pro.
3. Importador que cadastra os IDs de workspace e relatório no lugar dos links dos aplicativos, para migrar os 91 painéis de uma vez.

---

Newton Giovanni · [LinkedIn](https://www.linkedin.com/in/newton-giovanni/) · [portfólio](https://github.com/newgiovanni0833)
