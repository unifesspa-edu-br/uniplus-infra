# uniplus-api-host

API .NET 10 — composition root do monólito modular Uni+.

## Visão geral

Segundo [ADR-0097](https://github.com/unifesspa-edu-br/uniplus-api/blob/main/docs/adrs/0097-topologia-de-deploy-em-tres-apis-monolito-modular.md)
do repositório `uniplus-api` (accepted 2026-06-26), a topologia real do
backend Uni+ **não é** "uma API por módulo de negócio". São 3 executáveis:

- **Host** (este chart) — composition root (`Unifesspa.UniPlus.Host`) que
  hospeda os módulos internos **Selecao + Ingresso + Configuracao +
  OrganizacaoInstitucional** como class libraries co-hospedadas num único
  processo. Banco Postgres único `uniplus` com schema-por-módulo
  (`HasDefaultSchema`) + schema `wolverine` para o outbox. Uma única
  instância de Wolverine serve os 4 módulos.
- **Geo** (`apps/unifesspa-geo-api/`) — deployable autônomo, banco próprio.
- **Portal** (`apps/uniplus-api-portal/`) — deployable autônomo, banco próprio.

## Pré-requisitos

| Recurso | De onde vem |
|---|---|
| Role + database Postgres únicos (`uniplus`/`uniplus`) | Criados por `scripts/servicos-no-host/provisionar-bancos.sh` |
| Senha do role no Vault | `postgres` |
| Vault + External Secrets Operator | `platform/vault/` + `platform/external-secrets/` |
| `UniPlus__Encryption__LocalKey` (quando `encryption.provider=local`) | Secret K8s manual, não versionado — ver `extraEnv` no values.yaml do environment |

## Consulta de conta pelo CPF

A consulta para designação em banca fica desligada por padrão. Para ligá-la,
configure `uniplusApiHost.contasPorCpf` com os endereços, o cliente e a origem
do segredo no Vault ou em um Secret existente. Para usar o Vault:

1. O Job de migração roda antes do ExternalSecret. Antes do primeiro sync com a
   consulta ligada, crie no namespace o Secret da credencial a partir do Vault,
   sem exibir seu valor, e aponte `existingSecret` para ele.
2. Configure também `vaultPath` e habilite `externalSecrets`. Depois que o
   ExternalSecret tiver sido criado e seu Secret estiver disponível, em outro
   sync retire `existingSecret` para usar o Secret gerenciado pelo ExternalSecret.
   É o mesmo método em duas etapas usado pelo Geo.

A consulta depende da nova operação do Keycloak, ainda não publicada.

## Confirmação do e-mail da banca

Em `uniplusApiHost.selecao.confirmacaoDoEmailDaBanca.pedidoDeConfirmacao`:

- `INDISPONIVEL` não envia código nem exige confirmação (padrão).
- `OPCIONAL` envia código, mas não exige confirmação.
- `OBRIGATORIO` só conclui o envio dos documentos após a confirmação do endereço.

Para ligar, prepare a chave `uniplus-selecao-confirmacao-hmac` no Vault e a
versão da API, configure `OPCIONAL` e receba um código; depois configure
`OBRIGATORIO`. Os dois últimos valores exigem `uniplusApiHost.email.enabled: true`.

## Aviso da sessão da banca

`uniplusApiHost.selecao.avisoDaSessao.enderecoDosAgendamentos` informa o endereço
da página Meus agendamentos do portal para o e-mail de aviso. É opcional e vem
vazio; quando informado, deve ser uma URL absoluta HTTPS sem credenciais,
parâmetros ou fragmento.

## Kafka: sempre `Kafka__BootstrapServers` setado, nunca omitido

Diferente do chart `uniplus-api-portal` (que omite a env var
inteira via `{{- if kafka.enabled }}` quando desligado), este chart
**sempre** renderiza `Kafka__BootstrapServers` — com o valor real quando
`kafka.enabled=true`, ou `" "` (um espaço) quando `false`.

O host consulta essa configuração em dois pontos independentes do
`uniplus-api` (`Infrastructure.Core/Messaging/WolverineOutboxConfiguration.cs`
e `Selecao.API/SelecaoMessagingRegistration.cs`), ambos via
`string.IsNullOrWhiteSpace` — que trata `" "` como "vazio", desligando o
transporte Kafka de forma limpa sem disparar a validação fatal
`"Kafka:BootstrapServers populado mas SchemaRegistry:Url vazio"` (ADR-0051
do uniplus-api). Mesma receita documentada em
`uniplus-api/docker/docker-compose.monolito.yml`.

Omitir a env var por completo (o padrão do chart `uniplus-api-portal`) **não é
equivalente** aqui — descoberto por bug real durante a Task uniplus-infra#412
(revertida): sem a env var setada, o SDK Confluent.Kafka cai no default
`localhost:9092` e fica em loop de reconexão eterno, mantendo `/health`
(readiness) permanentemente `Unhealthy` mesmo com o transporte Wolverine
desligado.

## Roteamento path-based

Para expor o Host junto de outras APIs sob o mesmo FQDN, configure
`uniplusApiHost.ingress.pathPrefixes`. Cada item cria uma rota Traefik
`Host() && PathPrefix()` apontando para este mesmo Service, sem middleware de
`StripPrefix`: os controllers do Host recebem o caminho completo.

```yaml
uniplusApiHost:
  ingress:
    enabled: true
    host: uniplus-api-hml.192.168.21.134.nip.io
    pathPrefixes:
      - /api/selecao
      - /api/ingresso
      - /api/publicacoes
      - /api/profile
      - /openapi
```

`pathPrefixes` é opcional. Quando a lista está vazia ou ausente, o chart
mantém a rota `Host()` pura usada pelos ambientes existentes. Os prefixos
`/api/profile` e `/openapi` também pertencem ao Host e devem ser incluídos
quando forem expostos no mesmo domínio.

## Variáveis principais

| Variável | Default | Notas |
|---|---|---|
| `uniplusApiHost.database.name`/`username` | `uniplus`/`uniplus` | Banco único — uma só connection string, `UniPlusDb` (`ConnectionStrings__UniPlusDb`), serve ao contexto único dos módulos, ao outbox Wolverine e aos health checks; cada módulo usa o seu schema |
| `uniplusApiHost.kafka.enabled` | `false` | Desligado até o Apicurio Registry entrar no lab (issue #423) |
| `uniplusApiHost.registroDeAcesso.enabled` | `false` | Liga o Kafka do registro de acesso (`RegistroDeAcesso__Kafka__*`), independente de `kafka.enabled`. Exige `kafka.bootstrapServers` do bloco próprio e o usuário SCRAM no Vault (docs/RUNBOOKS.md) |
| `uniplusApiHost.schemaRegistry.url` | `""` | Feature off; ver bloco Kafka acima |
| `uniplusApiHost.oidc.enabled` | `true` | Bearer validation apenas — o Host não se autentica como client M2M contra nada |
| `uniplusApiHost.ingress.pathPrefixes` | `[]` | Lista opcional de subpaths do Host. Cada item gera `Host() && PathPrefix()` sem `StripPrefix`; vazia mantém `Host()` puro |

## Identidade da API para Google Workspace

O bloco `uniplusApiHost.googleWorkspace` começa desabilitado. Ao habilitá-lo,
informe a audiência HTTPS do provedor de federação, o endereço da conta de
serviço do Google Cloud e o endereço da conta organizadora do Workspace.
O token fica no contêiner da API em `/var/run/uniplus-google/token`. O valor
`GoogleWorkspace__ProxyUrl` destina-se aos clientes HTTP da integração.

Quando o Job de migrations está ligado, a API só pode habilitar o Google após
separar as ServiceAccounts. Em um primeiro sync, ligue apenas
`migrationJob.serviceAccount.create`. Depois de confirmar que a nova conta
existe, configure a role do Vault, se necessário, e ligue
`migrationJob.serviceAccount.use` em um segundo sync. O Job PreSync encontra
assim a conta antes de executar. O Job mantém a política de rede anterior e
recebe apenas o token necessário ao seu próprio fluxo.

O proxy interno aceita apenas CONNECT na porta 443 para os endereços Google
listados na configuração. Sua política de rede permite conexões só de pods da
API com a integração habilitada. Para reverter, desligue o bloco Google antes
de voltar o Job a usar a mesma conta da API.
