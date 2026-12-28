# Caminhos dos segredos no Vault

O Vault tem um KV v2 por sistema e ambiente. Cada KV é lido por uma `ClusterSecretStore` própria, com papel, ServiceAccount e política próprios, restrita aos namespaces do dono (ver [`platform/external-secrets`](../platform/external-secrets/README.md)).

| Sistema | KV (`<amb>` = `prd` ou `hml`) | Store | Namespaces atendidos |
|---|---|---|---|
| Uni+ | `uniplus-<amb>` | `uniplus` | `uniplus` |
| Geo | `geo-<amb>` | `geo` | `geo` |
| Plataforma | `plataforma-<amb>` | `plataforma` | namespaces de plataforma do ambiente (`kes`, `kafka-ui`, `redis-ui`, `apicurio-registry`, `keycloak-replica`, `observability-*`) |

Os charts guardam só o nome da store e o caminho interno (sem KV nem prefixo). Os scripts de `scripts/servicos-no-host/` recebem `<sistema>/<caminho interno>` e resolvem o KV pelo `AMBIENTE` obrigatório (`prd` ou `hml`).

## API acadêmica

Em `uniplus-<amb>`, lidos pelo chart `apps/unifesspa-academico` pela store `uniplus`:

| Caminho | Propriedades | Gravado por | Uso |
|---|---|---|---|
| `academico/bancos-leitura` | `username`, `password` | operador | credencial de leitura das bases acadêmicas |
| `academico/bancos-escrita` | `username`, `password` | operador | credencial opcional de escrita das bases acadêmicas |
| `harbor/leitura-cluster` | `username`, `password` | operador | robô de leitura de imagens do Harbor |

Em homologação, os caminhos de leitura e escrita das bases podem ter o mesmo valor; em produção, usam usuários próprios.

## Keycloak do cluster

Em `plataforma-<amb>`, lido pelo chart `apps/keycloak-replica` pela store `plataforma`, só quando a imagem vem do registro institucional (`externalSecrets.harborPull.enabled`):

| Caminho | Propriedades | Gravado por | Uso |
|---|---|---|---|
| `harbor/leitura-cluster` | `username`, `password` | operador | robô de leitura de imagens do Harbor |

## Observabilidade

Gravados por `provisionar-observabilidade.sh` em `plataforma-<amb>`, lidos pelos ExternalSecrets dos charts de `platform/observability/`:

| Caminho | Propriedades | Quem lê |
|---|---|---|
| `minio/loki` | `accesskey`, `secretkey`, `endpoint` (`<nome do host de dados>:9000`, sem esquema), `region` (`us-east-1`) | Loki (`loki-s3-creds`) |
| `minio/tempo` | as mesmas | Tempo (`tempo-s3-creds`) |
| `grafana/admin` | `username`, `password` | Grafana (`grafana-admin`) |

A store `plataforma` precisa listar `observability-grafana`, `observability-loki` e `observability-tempo` entre os namespaces atendidos.

## Kafka UI

Em `plataforma-<amb>`, lidos pelos ExternalSecrets do chart `apps/kafka-ui` (namespace `kafka-ui`). A credencial do Kafka UI é própria e só de leitura no broker; o chart recusa `kafka/admin` como caminho dela.

| Caminho | Propriedades | Gravado por | Quem lê |
|---|---|---|---|
| `kafka/kafka-ui` | `username` (`uniplus-kafka-ui-svc`), `password`, `ca_cert` (CA do broker) | `provisionar-kafka-ui.sh` (o `ca_cert` também é regravado por `renovar-certificado.sh`) | AKHQ, conexão SASL_SSL com o Kafka |
| `keycloak/kafka-ui` | `client_secret` | operador | AKHQ, login OIDC |
| `kafka-ui/jwt` | `signing_secret` | operador | AKHQ, assinatura da sessão |

## Keycloak institucional

O KV `oidc-prd` guarda os segredos do Keycloak institucional (`keycloak.unifesspa.edu.br`), que roda fora do cluster. Nenhuma store lê esse KV: ele é o original dos segredos que o pipeline do repositório `disi/uniplus-keycloak-providers` (GitLab institucional) recebe como variáveis protegidas.

| Caminho | Propriedades | Uso |
|---|---|---|
| `keycloak/banco` | `host`, `database`, `username`, `password` | banco `keycloak` no PostgreSQL da VM de infraestrutura |
| `keycloak/implantacao-ssh` | `private_key`, `public_key`, `known_hosts` | usuário `implantacao` do servidor, só a partir da VM de automação |
| `keycloak/admin-master` | `username`, `password` | administrador do realm `master` |
| `harbor/robo-ci` | `username`, `password` | robô do projeto `disi` no Harbor institucional |

Trocar um desses segredos começa no serviço que o valida (o role no PostgreSQL, a chave em `authorized_keys` do servidor, a senha no Keycloak, o robô no Harbor) segue no Vault e na variável do projeto no GitLab, e termina no botão `prd:implantar-versao`, que regrava o `.env` do servidor e recria o container com o valor novo.

## Segredo compartilhado

Um sistema não lê o KV de outro. O segredo usado por mais de um sistema é gravado no KV de cada um (os scripts de semente fazem isso):

| Segredo | Gravado em |
|---|---|
| `redis` | `uniplus`, `geo`, `plataforma` |
| `minio/root` | `uniplus`, `plataforma` |
| `kafka/admin` | `uniplus`, `plataforma` |
| `smtp` | `uniplus`, `plataforma` (vem de fora dos scripts) |

Ao trocar um desses segredos, trocar em todos os KVs da linha.

## Mapa antigo para novo

O caminho antigo ficava no mount `secret/`, sob um prefixo único do ambiente (`secret/<prefixo>/<caminho>`); a coluna abaixo lista só o `<caminho>`.

| Caminho antigo | KV | Caminho novo |
|---|---|---|
| `postgres/uniplus` | `uniplus-<amb>` | `postgres` |
| `postgres/portal` | `uniplus-<amb>` | `postgres-portal` |
| `uniplus-api-host/encryption` | — | descartado só depois de recifrar pelo Transit (abaixo) os dados gravados com ela |
| `keycloak/clients/uniplus-api-host` | `uniplus-<amb>` | `keycloak/uniplus-api-host` |
| `keycloak/clients/uniplus-api-portal` | `uniplus-<amb>` | `keycloak/uniplus-api-portal` |
| `keycloak/clients/uniplus-api-selecao` (client OAuth do Geo) | `uniplus-<amb>` | `keycloak/uniplus-api-selecao` |
| `minio/arquivos-candidato-api` | `uniplus-<amb>` | `minio/arquivos-candidato-api` |
| (novo) | `uniplus-<amb>` | `minio/termos-banca-api` |
| `minio/arquivos-candidato-verificador` | `uniplus-<amb>` | `minio/arquivos-candidato-verificador` |
| `rabbitmq/api` | `uniplus-<amb>` | `rabbitmq/api` |
| `rabbitmq/verificador` | `uniplus-<amb>` | `rabbitmq/verificador` |
| `kafka/uniplus-api-registro-acesso-svc` | `uniplus-<amb>` | `kafka/uniplus-api-registro-acesso-svc` |
| `kafka/ca` | `uniplus-<amb>` | `kafka/ca` |
| `kafka/admin` | `uniplus-<amb>` e `plataforma-<amb>` | `kafka/admin` |
| `minio/root` | `uniplus-<amb>` e `plataforma-<amb>` | `minio/root` |
| `redis/default` | `uniplus-<amb>`, `geo-<amb>` e `plataforma-<amb>` | `redis` |
| `smtp/uniplus` | `uniplus-<amb>` e `plataforma-<amb>` | `smtp` |
| `postgres/geo` | `geo-<amb>` | `postgres` |
| `geo/encryption` | — | descartado sem recifra: o Geo só cifra dados transitórios (respostas de idempotência por 24 h e cursores por 15 min) e passa ao Transit (abaixo) |
| `postgres/apicurio` | `plataforma-<amb>` | `postgres/apicurio` |
| `postgres/keycloak` | `plataforma-<amb>` | `postgres/keycloak` |
| `keycloak/admin` | `plataforma-<amb>` | `keycloak/admin` |
| `keycloak/clients/kafka-ui` | `plataforma-<amb>` | `keycloak/kafka-ui` |
| `keycloak/clients/apicurio-registry` | `plataforma-<amb>` | `keycloak/apicurio-registry` |
| `keycloak/clients/grafana` | `plataforma-<amb>` | `keycloak/grafana` |
| `kafka-ui/jwt` | `plataforma-<amb>` | `kafka-ui/jwt` |
| `redis-ui/basic-auth` | `plataforma-<amb>` | `redis-ui/basic-auth` |
| `rabbitmq/admin` | `plataforma-<amb>` | `rabbitmq/admin` |
| `minio/loki` | `plataforma-<amb>` | `minio/loki` |
| `minio/tempo` | `plataforma-<amb>` | `minio/tempo` |
| `kes/server` | `plataforma-<amb>` | `kes/server` |
| `kes/identities` | `plataforma-<amb>` | `kes/identities` |
| `kes/api-keys` | `plataforma-<amb>` | `kes/api-keys` |
| keystore do KES (chaves mestras cifradas): cada chave em `secret/kes/<chave>`, fora do prefixo do ambiente | `plataforma-<amb>` | `kes-keystore/<chave>` (prefixo exclusivo, em `kes.vault.kvPrefix`; KV em `kes.vault.kvEngine`) |
| `vault/root`, `vault-transit-bootstrap/token` | — | descartados (desenho antigo) |

## Transit (cifra)

Um mount Transit por sistema e ambiente. O mount genérico `transit/` deixa de existir. As chaves são AES-256-GCM, não exportáveis, sem backup em claro e com `deletion_allowed=false`; nunca se altera `min_decryption_version` nem se faz `trim`.

| Mount | Chaves | Quem usa | Operações |
|---|---|---|---|
| `uniplus-<amb>-transit` | `uniplus-selecao-identificadores-aesgcm`, `uniplus-selecao-sensiveis-aesgcm`, `uniplus-selecao-contatos-aesgcm`, `uniplus-discentes-identificadores-aesgcm`, `uniplus-idempotency-aesgcm`, `uniplus-email-aesgcm`, `uniplus-configuracao-identificadores-aesgcm`, `uniplus-configuracao-contatos-aesgcm` | `uniplus-api-host` (namespace `uniplus`) | `encrypt`, `decrypt` |
| `uniplus-<amb>-transit` | `uniplus-selecao-identificadores-hmac`, `uniplus-selecao-sensiveis-hmac`, `uniplus-selecao-confirmacao-hmac`, `uniplus-configuracao-identificadores-hmac`, `instalacao-codigo` | `uniplus-api-host` | `hmac` (e `hmac/<chave>/<algoritmo>`) |
| `geo-<amb>-transit` | `geo-idempotency-aesgcm`, `geo-cursor-aesgcm` | `unifesspa-geo-api` (namespace `geo`) | `encrypt`, `decrypt` |
| `plataforma-<amb>-transit` | `uniplus-kes-kek` | KES (namespace `kes`) | `encrypt`, `decrypt` |

Num Vault já em uso, `configurar-vault.sh` cria só a chave que falta e regrava a permissão das APIs com a lista atual; as chaves existentes não são trocadas, e o roteiro só confirma que a exclusão delas está bloqueada. A chave nova tem de existir antes de a versão da API que a usa entrar no ar.

Todas as operações são `update` sobre `<mount>/<operação>/<chave>`. O `uniplus-api-portal` não cifra (o `Program.cs` dele não registra a cifragem), então não tem role nem política. A `uniplus-kes-kek` mantém o nome porque protege arquivos já cifrados; onde ela já existe no mount `transit/`, move-se com `vault secrets move transit/ plataforma-<amb>-transit/` **antes** de rodar `configurar-vault.sh`, que recusa seguir enquanto ela estiver lá.

As chaves mestras do keystore só servem com a KEK que as cifrou: copiam-se os valores de `secret/kes/<chave>` para `plataforma-<amb>/kes-keystore/<chave>` sem alterá-los, junto com o `secrets move` do Transit e antes de o KES novo subir. Depois do corte, baixar um arquivo já existente confirma que o MinIO ainda o decifra.

O ambiente `uniplus-prd` nasce com `encryption.provider: vault` e não tem dado cifrado com a chave local. Um ambiente que já gravou dados com o provider `local` não troca de provider só por configuração: o que foi cifrado com a chave local fica ilegível para a API com o provider `vault`, e a chave só é descartada depois de recifrar esses dados pelo Transit, com a API parada.

## Roles e políticas no Vault

`configurar-vault.sh` cria, para cada sistema `<s>` em `uniplus`, `geo` e `plataforma`:

- o KV v2 `<s>-<amb>`;
- a política `external-secrets-<s>`, com `read` em `<s>-<amb>/data/*` e `<s>-<amb>/metadata/*`;
- a role Kubernetes `external-secrets-<s>`, ligada à ServiceAccount `external-secrets-<s>` do namespace `external-secrets`.

Para cada API que cifra, `configurar-vault.sh` cria a política e a role Kubernetes de mesmo nome, ligada à ServiceAccount de mesmo nome e ao namespace dela, com `update` só nas operações da tabela acima: `uniplus-api-host` (`uniplus`) e `unifesspa-geo-api` (`geo`).

O KES usa a política e a role `kes` (criadas por `provisionar-verificacao.sh`), com acesso só a `plataforma-<amb>/data/kes-keystore/*` (não alcança `kes/server` nem `kes/api-keys`) e a `encrypt`/`decrypt` da `uniplus-kes-kek` em `plataforma-<amb>-transit`. O KV `secret/` e a política `external-secrets-read` do desenho anterior deixam de ser criados.
