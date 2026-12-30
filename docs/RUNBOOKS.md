# Runbooks operacionais

Procedimentos do ambiente `uniplus-prd`. A decisão da topologia está na [ADR-015](adrs/ADR-015-producao-em-duas-vms-com-tls-e-atualizacao-manual.md). Os scripts ficam em `scripts/servicos-no-host/`, todos aceitam `--dry-run` e exigem `AMBIENTE=prd` ou `AMBIENTE=hml`; `bootstrap-app.sh` e `bootstrap-automacao.sh` aceitam somente `AMBIENTE=prd`. Em homologação, informe `INFRA_FQDN` para os scripts de provisionamento que usam a VM de dados; informe também os demais nomes e endereços exigidos por cada script. Os caminhos dos segredos no Vault estão em [vault-caminhos.md](vault-caminhos.md).

## Sumário

1. [Rotina](#1-rotina)
2. [Produção em três VMs](#2-produção-em-três-vms)
3. [Atualização de versão](#3-atualização-de-versão)
4. [Renovação do certificado](#4-renovação-do-certificado)
5. [Reinício das VMs e abertura do Vault](#5-reinício-das-vms-e-abertura-do-vault)
6. [Política do acervo público](#6-política-do-acervo-público)
7. [Observabilidade](#7-observabilidade)
8. [Diagnóstico](#8-diagnóstico)
9. [Instalação dos primeiros gestores de acessos](#9-instalação-dos-primeiros-gestores-de-acessos)
10. [Escopos da API acadêmica no Keycloak institucional](#10-escopos-da-api-acadêmica-no-keycloak-institucional)

## 1. Rotina

### 1.1 Verificação diária de saúde

1. No Grafana (`https://uniplus-grafana.unifesspa.edu.br` em produção; o host de cada ambiente vem dos values do repositório de implantação), conferir pods saudáveis, taxa de erro das APIs e consumer lag do Kafka.
2. No ArgoCD, conferir que nenhuma Application está `Degraded`.
3. Nas VMs, `systemctl is-active uniplus-postgres uniplus-redis uniplus-minio uniplus-kafka uniplus-rabbitmq` na infraestrutura.

O backup em armazenamento independente ainda não está definido (pedido à CTIC). Até lá, antes de
qualquer mudança: `pg_dumpall` do PostgreSQL e `vault operator raft snapshot save` do Vault, guardados
fora das VMs. O snapshot do Vault é tão necessário quanto o dump: sem as chaves do Transit, os dados
cifrados do banco e os arquivos do MinIO ficam ilegíveis.

### 1.2 Deploy de mudança via GitOps

A produção lê os charts deste repositório num commit fixado em `prd/versao.yaml` do repositório de implantação, nunca de `main` (ver [seção 3](#3-atualização-de-versão)). O fluxo de uma mudança é: PR aprovado e mesclado em `main`, validação em homologação, merge request no repositório de implantação que fixa o commit em `prd/` e aplicação pelos botões do pipeline.

Uma mudança de chart que REMOVE campo (item de `env`, volume, porta) só aparece na comparação do ArgoCD porque as Applications das aplicações comparam pelo cliente (anotação `ServerSideDiff=false` no repositório de implantação, [ADR-019](adrs/ADR-019-aplicacoes-comparam-pelo-cliente-no-argocd.md)). Sem essa anotação, a Application fica "Synced" e o recurso mantém o item removido; o caminho de emergência é subir a versão do `Chart.yaml`, que muda o rótulo `helm.sh/chart`.

### 1.3 Adicionar um segredo no Vault

1. Gravar no KV do sistema dono (`uniplus-prd`, `geo-prd` ou `plataforma-prd`), no caminho interno que o chart declara. Segredo usado por mais de um sistema é gravado no KV de cada um (ver [vault-caminhos.md](vault-caminhos.md)).

   ```bash
   vault kv put uniplus-prd/<caminho> chave=valor
   ```

2. No chart, apontar o `ExternalSecret` para a store do sistema (`uniplus`, `geo` ou `plataforma`) e para o caminho interno. A store só atende os namespaces do próprio sistema.
3. Conferir o Secret criado: `kubectl get secret <nome> -n <namespace>`.

### 1.4 Rollback

Voltar a versão em `prd/` por merge request no repositório de implantação e sincronizar de novo ([seção 3](#3-atualização-de-versão)). Em emergência, `kubectl rollout undo deployment/<nome> -n <namespace>`; como não há sync automático, o ArgoCD apenas mostra o desvio até o próximo sync manual.

## 2. Produção em três VMs

| VM | IP | Papel |
|---|---|---|
| `uniplus-prod-app` | `200.139.48.121` | K3s: Traefik (80/443), ArgoCD, Vault, External Secrets, KES, APIs, web, Apicurio, verificador, ClamAV, observabilidade |
| `uniplus-prod-infra` | `200.139.48.122` | Docker + systemd: PostgreSQL com PostGIS, MinIO, Redis, Kafka, RabbitMQ; dados em `/var/lib/uniplus` |
| `uniplus-prod-automacao` | `200.139.48.114` | Docker + GitLab Runner `uniplus-prd`: jobs de implantação de produção do repositório de implantação; sem aplicação e sem dados |

As aplicações alcançam a infraestrutura pelo nome `uniplus-prod-infra.unifesspa.edu.br`, que o certificado curinga `*.unifesspa.edu.br` valida. Não há CA interna.

### 2.1 Portas

Firewall já ativo. A infraestrutura aceita só de `200.139.48.121`: 5432 (PostgreSQL), 6379
(Redis), 9000 (MinIO), 9092 (Kafka), 5671 (RabbitMQ AMQPS) e 15671 (gerência do RabbitMQ). A VM de
aplicação aceita 22, 80 e 443 de fora e as redes de pods e serviços (`10.42.0.0/16`, `10.43.0.0/16`).

Uma porta a mais é necessária: **7373 na VM de aplicação, apenas para `200.139.48.122`**. O MinIO
(infraestrutura) chega ao KES (cluster) por ela, com TLS e validação do certificado. O
`bootstrap-app.sh` abre a regra; o chart do KES a repete na NetworkPolicy (`kes.networkPolicy.hostCidrs`).
O KES é alcançado pelo nome `uniplus-prod-app.unifesspa.edu.br` (variável `KES_HOST`), que precisa
resolver para `200.139.48.121`.

### 2.2 Certificado

O par fica só nas VMs, nunca no Git: `/etc/uniplus/tls/unifesspa.edu.br.key` (0600) e
`/etc/uniplus/tls/unifesspa.edu.br-bundle.crt`. Quem opera a VM o instala antes de qualquer script.

Permissões: `/etc/uniplus` e `/etc/uniplus/tls` com `755`, para que os clientes leiam a cadeia
(`-bundle.crt`); a chave privada fica `600`, de `root`. Com `700` ou `750` nos diretórios, os clientes
falham ao ler a cadeia (sintoma: `curl` com erro 77).

### 2.3 Imagens do MinIO

As imagens `quay.io/minio/minio`, `quay.io/minio/mc` e `quay.io/minio/kes` exigem autenticação no
registro. Copiá-las de uma origem que já as tenha, para o runtime de cada VM:

- **`uniplus-prod-infra`** (MinIO e `mc` rodam no Docker, pelo `instalar-minio.sh`; a CLI do KES gera
  as identidades e cria a chave dos arquivos). As tags são as que os scripts usam:

  ```bash
  docker save quay.io/minio/minio:RELEASE.2025-09-07T16-13-09Z quay.io/minio/mc:latest \
    quay.io/minio/kes:2025-03-12T09-35-18Z -o minio-docker.tar           # na origem
  docker load -i minio-docker.tar                                        # na VM de infraestrutura
  ```

- **`uniplus-prod-app`** (o KES roda no K3s):

  ```bash
  docker save quay.io/minio/kes:2025-03-12T09-35-18Z -o kes.tar          # na origem
  sudo k3s ctr images import --platform linux/amd64 kes.tar              # na VM de aplicação
  ```

O `--platform linux/amd64` evita um import truncado no containerd.

### 2.4 Bootstrap (ordem)

Em `AMBIENTE=hml`, o preparo da VM de dados exige `INFRA_FQDN`, `INFRA_IP`, `APP_IP` e
`AUTOMACAO_IP`. Se não houver VM de automação, declare `AUTOMACAO_IP=` vazio:

```bash
AMBIENTE=hml INFRA_FQDN="<nome-da-vm-de-dados>" INFRA_IP="<endereco-da-vm-de-dados>" \
  APP_IP="<endereco-da-vm-de-aplicacao>" AUTOMACAO_IP= \
  ./scripts/servicos-no-host/bootstrap-infra.sh --dry-run
```

1. **Infra:** `scripts/servicos-no-host/bootstrap-infra.sh` na `uniplus-prod-infra`. Sobe os cinco
   serviços só com TLS (portas sem TLS desligadas) e libera as portas para a VM de aplicação.
2. **App:** `scripts/servicos-no-host/bootstrap-app.sh` na `uniplus-prod-app`. Instala K3s,
   Helm e ArgoCD, grava a reescrita do CoreDNS que leva o nome do Vault ao Service dele
   (ConfigMap `coredns-custom`, ver [2.5](#25-tls-do-vault)), publica o Secret `uniplus-unifesspa-tls`
   (inclusive no namespace `vault`) e registra o cluster com os labels de ambiente. Nada é sincronizado.
   Em seguida, à mão: criar o Secret `repositorio-uniplus-deploy` com um token de leitura do
   repositório de implantação. No bootstrap o Vault ainda não está aberto, então o token é sempre
   um novo, criado no GitLab por um Maintainer (Configurações > Repositório > Tokens de implantação,
   escopo `read_repository`); o anterior é revogado. Depois do passo 5 ele é guardado no Vault de
   produção (KV `plataforma-prd`, caminho `gitlab/uniplus-deploy`). O token vai por stdin, sem
   quebra de linha final:

   ```bash
   printf '%s' "$TOKEN" | kubectl -n argocd create secret generic repositorio-uniplus-deploy \
     --from-literal=type=git --from-literal=url=<URL do repositório de implantação> \
     --from-literal=username="$USUARIO_DO_TOKEN" --from-file=password=/dev/stdin \
     --dry-run=client -o yaml | kubectl apply -f -
   kubectl -n argocd label secret repositorio-uniplus-deploy --overwrite \
     argocd.argoproj.io/secret-type=repository
   ```

   O `apply` cria o Secret ou troca o token num cluster que já o tenha.

   Depois, aplicar
   `prd/raiz.yaml` de um checkout da `main` do repositório de implantação (GitLab institucional),
   sincronizando a raiz **sem prune**. Ela gera o projeto, os ApplicationSets e o verificador.
   Até a rota do ArgoCD existir (passo 9 do resumo do bootstrap), o acesso é por port-forward a partir
   da VM, com o usuário `admin` e a senha inicial:

   ```bash
   kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
   kubectl -n argocd port-forward svc/argocd-server 8080:80    # http://localhost:8080 por túnel SSH (server.insecure)
   ```
3. **Plataforma:** no ArgoCD, sincronizar à mão, nesta ordem, `platform-storage` (a StorageClass que
   o Vault usa), `platform-traefik`, `platform-external-secrets` e `platform-vault`.
4. **Vault:** inicializar e abrir (Shamir 5/3, ver [seção 5](#5-reinício-das-vms-e-abertura-do-vault)), fora dos scripts.
5. **Preparar o Vault:** `configurar-vault.sh` habilita primeiro a auditoria em dois destinos, `stdout/`
   (saída do pod) e `file/` (`/vault/audit/audit.log`, rotacionado pelo sidecar `audit-rotate`), e
   confere-se com `vault audit list`. Depois monta um KV v2 por sistema (`uniplus-prd`, `geo-prd` e
   `plataforma-prd`), habilita `auth/kubernetes` e cria, para cada sistema, uma política de leitura só no
   próprio KV e a role `external-secrets-<sistema>`. Monta também um Transit por sistema
   (`uniplus-prd-transit`, `geo-prd-transit`, `plataforma-prd-transit`), cria as chaves de cifra e, para
   `uniplus-api-host` e `unifesspa-geo-api`, a política e a role com `update` só nas chaves de cada um,
   incluindo `uniplus-selecao-contatos-aesgcm` e a permissão da API (tabela em
   [`vault-caminhos.md`](vault-caminhos.md)). Idempotente. Precisa rodar antes de qualquer
   segredo ser semeado e antes do `provisionar-verificacao.sh`, que exige a `uniplus-kes-kek`.
6. **Segredos e bancos**, na `uniplus-prod-infra`, com o Vault aberto e o token em mãos (pedido sem
   eco), nesta ordem: `semear-vault.sh`, `provisionar-bancos.sh`, `provisionar-kafka.sh` (tópico
   e usuário SCRAM do registro de acesso, CA do broker), `provisionar-kafka-ui.sh` (credencial do
   Kafka UI, [runbook](RUNBOOK-KAFKA-UI.md)), `provisionar-verificacao.sh` e `provisionar-rabbitmq.sh`. Todos falam com `https://uniplus-vault.unifesspa.edu.br`.
7. **Segredos que vêm de fora** (não nascem em nenhum script; quem opera os grava no Vault):
   `smtp` (`host`, `username`, `password`), nos KVs `uniplus-prd` e `plataforma-prd` e o `client_secret` de cada client
   do Keycloak institucional, em `uniplus-prd` (`keycloak/uniplus-api-host`, `keycloak/uniplus-api-portal`,
   `keycloak/uniplus-api-selecao`) e em `plataforma-prd` (`keycloak/kafka-ui`, `keycloak/apicurio-registry`). Os
   clients são criados à parte no `keycloak.unifesspa.edu.br`.
8. **Primeiro sync da API em dois tempos:** `primeiro-sync.sh` (na VM de aplicação). O Job de
   migration (`PreSync`) roda antes da fase Sync e precisa da ServiceAccount e dos Secrets (banco,
   Redis, OAuth do Geo, RabbitMQ, e-mail) que só nascem nela; num ambiente vazio ele falharia e o
   ArgoCD abortaria o sync sem criar nada. No primeiro tempo o script faz um sync completo com o
   Job desligado só naquela operação (`uniplusApiHost.migrationJob.enabled=false` em
   `operation.sync.sources`; o `spec` e os values não mudam). Sem o hook, a fase Sync cria a
   ServiceAccount e os ExternalSecrets, e o schema é aplicado no boot do pod, correto num banco vazio.
   O script espera os Secrets e lista o que faltar no Vault. No segundo tempo, o sync normal da
   Application `uniplus-api-host` executa o Job com tudo já criado. Só o primeiro sync precisa dos
   dois tempos.
9. **Rota do ArgoCD:** `kubectl apply -f environments/uniplus-prd/argocd-ingressroute.yaml`
   (depois de o Traefik registrar os CRDs). Hosts de administração respondem só à rede institucional
   e à VPN (`middlewares.adminInterno.sourceRange`: `200.139.48.0/25` e `192.168.90.0/24`).
10. **Aplicações:** sincronizar as demais Applications, uma a uma, incluindo o KES com
    `uniplus-documentos-das-bancas` em `kes.outrasChaves`. Depois do KES saudável, rodar
    `provisionar-arquivos-candidato.sh` na infraestrutura, com `PRAZO_ENVIO_TERMOS_DIAS`
    definido para o prazo de retenção dos envios não verificados. Informe também `KES_HOST`
    com o nome ou endereço presente no certificado servido pelo KES e `KES_CA_FILE` com o
    caminho legível do certificado de confiança. Com certificado próprio, use o certificado
    do próprio KES; com certificado do domínio, use a cadeia da autoridade que o assinou.
    Os dois dados são obrigatórios também em `--dry-run`. A conexão confere o certificado
    e o endereço antes de acessar o Vault ou alterar o armazenamento.

Em um ambiente que já existe, para preparar os termos das bancas, execute o passo 5,
`provisionar-verificacao.sh` do passo 6 e a preparação do KES e dos arquivos do passo 10,
nessa ordem. A credencial da API para os arquivos do candidato não muda; a do verificador passa
a alcançar também os dois buckets dos termos. Em seguida, tanto no ambiente novo quanto no existente:

1. Configure `uniplusApiHost.termosDaBanca.criarCredencial: true` e sincronize a API para criar a credencial.
2. Configure `uniplusApiHost.termosDaBanca.enabled: true` e sincronize a API.

Confira se o KES e a API estão saudáveis, se o Secret da credencial foi criado e se o provisionamento
confirmou os buckets, as chaves e as políticas. Para voltar, desligue `uniplusApiHost.termosDaBanca.enabled`
e sincronize a API; os arquivos e a chave permanecem guardados.

O emissor OIDC é o Keycloak institucional (`https://keycloak.unifesspa.edu.br/realms/unifesspa`).

### 2.5 TLS do Vault

O listener do Vault serve TLS com o certificado do domínio, montado do Secret `uniplus-unifesspa-tls` do
namespace `vault` (`tls.crt` com a cadeia completa). Nada fala com o Vault em texto claro, e nenhum cliente
pula a validação do certificado.

- **Nome:** o curinga não cobre `*.svc.cluster.local`, então os consumidores dentro do cluster
  (External Secrets, KES, APIs) chamam `https://uniplus-vault.unifesspa.edu.br:8200`. O nome é parâmetro do
  ambiente (values e `NOME_DO_VAULT` nos scripts; em outro ambiente que não `prd` a variável é obrigatória).
- **Resolução no cluster:** o `bootstrap-app.sh` grava o ConfigMap `coredns-custom` (`vault.override`),
  que o CoreDNS do K3s importa. Ele reescreve o nome público para `platform-vault.vault.svc.cluster.local`
  e devolve a resposta com o nome original. O ConfigMap não é do K3s, então `kubectl apply` é
  idempotente e uma atualização do K3s não o apaga; o CoreDNS só o relê ao reiniciar, e o script o
  reinicia quando o ConfigMap muda. Conferir de dentro do cluster:
  `kubectl -n vault exec platform-vault-0 -c vault -- nslookup uniplus-vault.unifesspa.edu.br` deve devolver o
  ClusterIP do Service `platform-vault`.
- **Validação:** as imagens do External Secrets (distroless) e do KES (UBI micro com o bundle de CAs) trazem as
  CAs públicas, as APIs .NET usam o repositório de CAs do sistema (já validam o Keycloak e o MinIO com o
  mesmo certificado), e o Traefik valida o backend pelo `ServersTransport` com `serverName` igual ao nome do
  Vault. Nada usa `skip-verify`. Se a cadeia entregue não chegar a uma raiz dessas imagens, a correção é
  completar a cadeia em `tls.crt`, não relaxar a validação.
- **Scripts:** sem `VAULT_URL`, abrem um port-forward para o pod e o `curl` resolve o nome do Vault para
  `127.0.0.1` só naquela porta; o certificado continua sendo validado pelo nome. A CLI dentro do pod
  (`kubectl -n vault exec platform-vault-0 -c vault -- vault status`) valida pelo `VAULT_TLS_SERVER_NAME`.
- **Renovação:** o `renovar-certificado.sh` troca o Secret, espera o kubelet projetá-lo no pod, manda o Vault
  reler o listener com `SIGHUP` (sem reiniciar, para não selá-lo) e confere o certificado servido.

### 2.6 Não verificável sem as VMs

Os scripts e os valores foram validados por renderização, `shellcheck` e `--dry-run`. Dependem de
conferência na primeira execução real: a imagem `postgis/postgis:18-3.6` aceitar `hba_file` e
`ssl_key_file` nos caminhos montados, o dono do diretório TLS de cada container (uids 999, 1000 e
100), o nome DNS `uniplus-prod-app` para o KES, a ordem de sync no ArgoCD e a sintaxe da reescrita do
CoreDNS (conferir com o `nslookup` da seção 2.5 antes de abrir o Vault).

### 2.7 VM de automação

A `uniplus-prod-automacao` executa os jobs de implantação de produção, numa máquina separada das VMs
de aplicação e de dados: o runner e o Docker dos jobs não rodam nelas. A rede não é isolada: um job
alcança os serviços de produção visíveis da rede institucional e usa as credenciais que o pipeline lhe
entrega, por isso o runner só aceita jobs de branch protegida. Não guarda estado, e por isso
dispensa backup e alta disponibilidade. Se ela cair, só a implantação em produção para.

1. **Token do runner:** um Maintainer cria o runner no projeto de implantação (GitLab, *Settings >
   CI/CD > Runners > New project runner*) com a tag `uniplus-prd`, sem jobs sem tag e só para branch
   protegida. O token (`glrt-...`) é mostrado uma vez.
2. **Bootstrap:** na VM, pela rede institucional ou pela VPN, com o token na entrada padrão (nunca
   como argumento):

   ```bash
   AMBIENTE=prd ./scripts/servicos-no-host/bootstrap-automacao.sh --dry-run
   AMBIENTE=prd ./scripts/servicos-no-host/bootstrap-automacao.sh < arquivo-com-o-token
   ```

   No console da VM, sem SSH, a origem não é conhecida: rodar com `CONSOLE=1` antes do comando.
   O script desliga o swap, troca as chaves SSH de host e o `machine-id` quando forem as do template,
   liga o ufw com SSH só da rede institucional (`200.139.48.0/25`) e da VPN (`192.168.90.0/24`),
   removendo qualquer outra regra de entrada, confere as atualizações automáticas, instala Docker e o GitLab Runner na versão do runner de
   homologação, agenda a limpeza semanal das imagens e registra o runner: executor Docker não
   privilegiado, um job por vez, sem o socket do Docker nos jobs.
3. **Depois de trocar as chaves de host:** atualizar o `known_hosts` de quem acessa a VM
   (`ssh-keygen -R "$IP_DA_VM"`, com `IP_DA_VM` trocado pelo endereço da VM) e conferir a impressão digital que o script mostra no fim.
4. **Conferir:** o runner aparece *online* no projeto de implantação.
5. **Trocar a versão do runner:** mudar `RUNNER_VERSAO` no script e reexecutá-lo só sem implantação
   em andamento no pipeline, porque a atualização do pacote reinicia o serviço e interromperia o job.

## 3. Atualização de versão

Nenhuma Application de produção tem `syncPolicy.automated`. A versão dos charts e os values de
produção vêm do repositório de implantação (GitLab institucional), pasta `prd/`, e só chega lá o que
já roda em homologação ([ADR-016](adrs/ADR-016-producao-le-o-repositorio-de-implantacao.md)). Quem
aplica é o pipeline, no runner `uniplus-prd` da VM de automação
([ADR-017](adrs/ADR-017-producao-aplicada-pelo-pipeline-na-vm-de-automacao.md)).

1. **Copiar a versão de HML:** o botão `prd:copiar-versao-de-hml:<componente>` confere a versão
   que roda em homologação e copia para `prd/` a versão e o digest da imagem conferida. Produção
   passa a referenciar a imagem como `tag@sha256:…`. Não implanta nada.
2. **Implantar:** no mesmo pipeline, o botão `prd:implantar-versao:<componente>`, com a API host
   antes dos demais. Na API host, o botão é `prd:backup-antes-de-implantar:uniplus-api-host`: faz o
   backup cifrado do PostgreSQL e o snapshot do Vault, guardados como artefato do job, e o
   `prd:implantar-versao:uniplus-api-host` segue sozinho. O implantar:
   - recusa implantar se `prd/` mudou depois da cópia;
   - sincroniza sem prune, espera a saúde, confere o digest em execução e roda a fumaça.

   Se a migration falhar, não apertar de novo: seguir o item 4.
3. **Hooks presos:** se o sync da API host ficar em `Running`, conferir se algum Job ou Pod ficou
   com o finalizer `argocd.argoproj.io/hook-finalizer` de um sync anterior.

   ```bash
   kubectl get jobs,pods -A -o json | jq -r '.items[] | select((.metadata.finalizers // []) | index("argocd.argoproj.io/hook-finalizer")) | [.kind, .metadata.namespace, .metadata.name] | @tsv'
   ```

4. **Restaurar o backup:** baixar os artefatos do job de backup (`*.gpg` e `SHA256SUMS`), conferir
   com `sha256sum -c SHA256SUMS` e decifrar com a chave privada do sistema, guardada fora das VMs
   (`gpg -d arquivo.gpg > arquivo`). O que for gravado entre o backup e a restauração se perde.
   - **PostgreSQL**, como superusuário na VM de infraestrutura, só nos bancos que a migration
     alterou:
     1. no ArgoCD, escalar para zero todo Deployment que usa esses bancos (a API host usa
        `uniplus`) e conferir que não há conexão aberta neles (`pg_stat_activity`);
     2. conferir os roles: se algum dono de banco ou de objeto não existir mais, recriar só ele a
        partir de `globais.sql` (os existentes ficam como estão, com as senhas do Vault);
     3. para cada banco, recriá-lo a partir do dump, que traz o próprio `CREATE DATABASE`:
        `dropdb --force <banco>` e
        `pg_restore --create --exit-on-error -d postgres <banco>.dump`.
        Recriar o banco remove também o que a migration criou antes de falhar.
   - **Vault:** `vault operator raft snapshot restore -force vault.snap`, com o token raiz; as
     chaves de abertura continuam as mesmas. O comando volta antes de a restauração terminar:
     esperar no log do Vault a conclusão da restauração e `vault status` com `Sealed false`
     (se selar, abrir como na seção 5). Depois, forçar o refresh dos ExternalSecrets (anotação
     `force-sync` com a hora atual) e conferir `status.refreshTime` posterior à restauração antes
     do item 5.
5. **Reverter:** voltar em `prd/`, por merge request no repositório de implantação, a versão e o
   digest que produção executava antes. No histórico de sync da Application (o ArgoCD só registra
   syncs bem-sucedidos), pegar a última entrada **anterior à atualização que se quer desfazer** e,
   nela, a revisão da source do repositório de implantação; o `prd/` dessa revisão traz o par.
   Depois do merge, sincronizar à mão, no ArgoCD de produção, as Applications do componente: os
   botões não servem para reverter, porque o prd:copiar-versao-de-hml copia a versão de homologação. O sync
   recria as réplicas que o item 4 zerou já na versão anterior, compatível com o banco
   restaurado. Mudança de charts ou de values de produção também é por merge request lá.
6. **Credenciais do pipeline:** variáveis protegidas e mascaradas do repositório de implantação,
   cada uma restrita ao ambiente dos jobs que a usam: `ARGOCD_TOKEN_PRD` a `producao/*`, as do
   backup a `producao-backup/*`. Para trocá-las:
   - `ARGOCD_TOKEN_PRD`: token da conta `uniplus-pipeline` no ArgoCD de produção;
   - `PG_BACKUP_PASSWORD`: a senha em `plataforma/postgres/backup` no Vault, do role
     `uniplus_backup` (`provisionar-bancos.sh`);
   - `VAULT_SNAPSHOT_ROLE_ID` e `VAULT_SNAPSHOT_SECRET_ID`: do AppRole `uniplus-backup-snapshot`
     (`configurar-vault.sh`), lidos com `vault read auth/approle/role/uniplus-backup-snapshot/role-id`
     e criados com `vault write -f auth/approle/role/uniplus-backup-snapshot/secret-id`. O
     secret_id não vence; o token que o backup recebe dura 15 minutos e só lê o snapshot.

## 4. Renovação do certificado

Nas duas VMs, uma de cada vez, com o mesmo par novo:

```bash
AMBIENTE=prd ./scripts/servicos-no-host/renovar-certificado.sh --vm=infra --cert=novo-bundle.crt --key=nova.key
AMBIENTE=prd ./scripts/servicos-no-host/renovar-certificado.sh --vm=app   --cert=novo-bundle.crt --key=nova.key
```

O script confere chave, validade e nome, guarda o par anterior em `/etc/uniplus/tls/anterior`,
reinstala o par para cada serviço e reinicia `uniplus-postgres`, `uniplus-redis`, `uniplus-minio`,
`uniplus-kafka` e `uniplus-rabbitmq` (infra), ou atualiza o Secret TLS dos namespaces, regrava no
Vault o certificado do KES e o CA do Kafka (`kafka/ca`, `kafka/admin` e, se existir, `plataforma/kafka/kafka-ui`), manda o Vault reler o
certificado do listener (`SIGHUP`, sem selá-lo), espera os ExternalSecrets
sincronizarem e reinicia o KES (app). Na infra também troca o `kes.crt` em que o MinIO confia.
Fazer a VM de aplicação primeiro. O script fala com o Vault por port-forward neste host. Os clientes revalidam o certificado na próxima conexão; conferir depois com
`openssl s_client -connect uniplus-prod-infra.unifesspa.edu.br:5432 -starttls postgres`.

## 5. Reinício das VMs e abertura do Vault

- **Infra:** as cinco unidades `uniplus-*` sobem sozinhas (`systemctl is-active uniplus-postgres
  uniplus-redis uniplus-minio uniplus-kafka uniplus-rabbitmq`).
- **App:** o K3s e o ArgoCD voltam sozinhos. O Vault volta **selado** (Shamir 5/3, ADR-014):
  abrir pela interface em `https://uniplus-vault.unifesspa.edu.br` (restrita à rede institucional) ou
  por `kubectl -n vault exec -it platform-vault-0 -c vault -- vault operator unseal` com três das cinco
  chaves. Enquanto selado, o External Secrets não renova
  segredos e as aplicações novas não sobem. Reiniciar a infra antes da app evita erros de conexão
  no início.

A inicialização do Vault (`operator init`, 5 chaves, limiar 3) é manual e fora dos scripts; cada
chave vai a um custodiante diferente.

## 6. Política do acervo público

A leitura anônima do bucket `uniplus-acervo-publico` só vale para quem chega pelo Traefik. O
`instalar-minio.sh` gera a política do modelo `scripts/servicos-no-host/minio/acervo-publico.policy.json.modelo`,
com `aws:SourceIp` igual a `APP_CIDR` (por padrão `200.139.48.121/32`, o IP da VM de aplicação, porque em
produção o Traefik alcança o MinIO por outra máquina e a origem da conexão é o IP público dela; num host
só, é a rede de pods). Quem precisar de outra regra informa `ACERVO_PUBLICO_POLICY_FILE`, que vale como está. Um `GET` anônimo
direto em `uniplus-prod-infra.unifesspa.edu.br:9000` a partir de outro IP é recusado.

### 6.1 Arquivos dos modelos de documento

- Os arquivos ficam no bucket `uniplus-acervo-publico`, em
  `configuracao/modelos-documento/{modeloId}/arquivos/{arquivoId}/{hash}.{ext}` (ADR-0132 do
  uniplus-api, emenda 3). O prefixo novo não exigiu mudança: a política já permite somente
  `s3:GetObject` em `uniplus-acervo-publico/*`, sem `s3:ListBucket`, restrito à rede da borda (o Traefik, ponto de entrada público)
  (em HML, `10.42.0.0/16`); a rota `/acervo/<chave>` atende qualquer chave do bucket.
- Em HML, em 05/12/2026, um arquivo fictício de cada formato (PDF, DOCX, XLSX, ODT e ODS),
  removido ao fim, retornou 200 na leitura anônima pela borda, com conteúdo igual ao enviado,
  tipo de conteúdo correspondente, `Cache-Control: public, max-age=31536000, immutable` e
  `X-Content-Type-Options: nosniff`; HEAD retornou os mesmos cabeçalhos e status. PUT, POST,
  DELETE e PATCH pela borda retornaram 404 sem gravar. A leitura direta pela porta de dados,
  fora da origem permitida, retornou 403. A listagem anônima da raiz, com `?list-type=2` e com
  `?prefix=configuracao/modelos-documento/`, pela borda e direto na porta 9000 do MinIO, retornou 403 sem
  listar objetos; a porta de dados com nome próprio (`uniplus-arquivos-hml.unifesspa.edu.br`) recusou o bucket do acervo com 404.
- A API grava `Content-Disposition` ao copiar o arquivo; a borda não altera esse cabeçalho. Na
  API v0.81.0, PDF é gravado como `inline` (abre no navegador) e os demais como `attachment`
  (baixam). Para sempre baixar o PDF do modelo, a API precisa gravar `attachment` nesse prefixo;
  a alteração está em tratamento na API (uniplus-api#3438).
- Em HML, a API usa `AcervoPublico__EnderecoBase=https://uniplus-hml.unifesspa.edu.br/acervo` e
  `AcervoPublico__Bucket=uniplus-acervo-publico`, iguais aos do repositório de implantação; o
  endereço seguido da chave responde 200.
- Em HML, a rota da borda não tem limite de taxa nem cache para nenhum arquivo do acervo; atos e modelos
  passam pelos mesmos dois tratamentos: reescrita do caminho e limpeza de cabeçalhos. Isso é
  tratado em uniplus-infra#591.
- PRD ainda não foi conferido; os mesmos passos, com `https://uniplus-acervo.unifesspa.edu.br` e origem `200.139.48.121/32`, só ocorrerão após aprovação da conferência de HML e ordem expressa do líder técnico.

## 7. Observabilidade

Os cinco charts de `platform/observability/` (Prometheus, Loki, Tempo, OTel Collector e Grafana)
ficam desligados até o ambiente ligá-los no repositório de implantação, depois dos passos abaixo. As
decisões estão nas ADR-011, 012 e 013.

### 7.1 Provisionamento (uma vez por ambiente)

Na VM de dados, com o Vault aberto:

```bash
AMBIENTE=prd ./scripts/servicos-no-host/provisionar-observabilidade.sh --dry-run
AMBIENTE=prd ./scripts/servicos-no-host/provisionar-observabilidade.sh
```

Em `AMBIENTE=hml`, informe também `INFRA_FQDN` (nome da VM de dados) e `VAULT_URL` ou
`NOME_DO_VAULT`. O script cria os buckets `loki-chunks` e `tempo-traces`, os usuários `loki-svc` e
`tempo-svc` (políticas `loki-rw` e `tempo-rw`, restritas ao próprio bucket) e grava no Vault
`plataforma/minio/loki`, `plataforma/minio/tempo` e `plataforma/grafana/admin`. É idempotente: o que
já existe no Vault é preservado e nunca regerado. Antes de ligar o Grafana, o Secret do certificado
precisa existir em `observability-grafana` (`publicar_segredo_tls` e a renovação já incluem o
namespace).

O ambiente também informa, nos values do repositório de implantação:

- a store `plataforma` atendendo `observability-grafana`, `observability-loki`, `observability-tempo` e
  `observability-prometheus` (o Alertmanager lê o segredo `smtp`);
- StorageClass de Prometheus, Alertmanager, Grafana, Loki e Tempo (`hml-local-nvme` ou `prod-local-nvme`);
- `lokiWrapper` e `tempoWrapper`: `networkPolicy.minioCIDR` (IP do host de dados, `/32`) e
  `kubeApiCidrs` (IP do host do cluster, `/32`);
- `otelCollectorWrapper.networkPolicy.kubeApiCidrs`;
- `otelCollector.extraEnvs` com os três endpoints (a lista não faz merge no Helm; passe as três):
  `LOKI_OTLP_ENDPOINT`, `TEMPO_OTLP_ENDPOINT` e `PROMETHEUS_REMOTE_WRITE_ENDPOINT`, com os Services
  `platform-observability-loki` (porta 3100, caminho `/otlp`), `platform-observability-tempo`
  (porta 4318) e `platform-observability-pro-prometheus` (porta 9090, caminho `/api/v1/write`);
- `grafana.admin.existingSecret: grafana-admin` e `grafana.externalSecrets.admin.enabled: true`.

`environments/uniplus-prd/values.yaml` mostra o conjunto completo e é o que o CI renderiza.

### 7.2 Ordem de ligar

1. `prometheus` (instala os CRDs de ServiceMonitor e PrometheusRule).
2. `loki` e `tempo`.
3. `otelcol`.
4. `grafana`.

Depois, nas APIs, `otel.enabled: true` com
`exporter.endpoint: http://otelcol.observability-otelcol.svc.cluster.local:4317` e `protocol: grpc`.
Cada API com OTLP ligado entra também na lista `otelCollector.alternateConfig.receivers.filelog.exclude`
do ambiente (com a exclusão do próprio coletor repetida, porque a lista substitui a do chart), para o
log dela não chegar duas vezes ao Loki. API sem OTLP fica fora dessa lista: o arquivo do contêiner é o
único caminho do log dela.
O verificador (`apps/verificador-rede`) só emite OTLP depois de ganhar a regra de egress para o
`observability-otelcol`.

### 7.3 Acesso ao Grafana

A rota é a IngressRoute do chart, no host definido em `grafana.ingressRoute.host`; em produção, com
o middleware `uniplus-admin-interno`, só a rede institucional e a VPN chegam. O login é o usuário e a
senha de `plataforma/grafana/admin` (propriedades `username` e `password`). Para ler:
`vault kv get -mount=plataforma-<amb> grafana/admin`. O Grafana só aplica essa senha na primeira
subida; depois ela fica no banco do PVC. Para trocar:

1. regravar o caminho no Vault e forçar o ExternalSecret, conferindo que o Secret `grafana-admin`
   mudou;
2. aplicar a nova senha no banco, lida do Vault direto para a entrada padrão, sem passar pela tela:
   `vault kv get -mount=plataforma-<amb> -field=password grafana/admin | kubectl -n observability-grafana exec -i deploy/platform-observability-grafana -c grafana -- grafana cli admin reset-admin-password --password-from-stdin`;
3. reiniciar o Deployment, para os sidecars de dashboards e fontes de dados lerem a senha nova.

Sem o passo 2, a senha antiga continua valendo.

**Login pelo Keycloak (ambiente com Keycloak próprio, hoje HML).** O client `grafana` do realm recebe
o host do ambiente em `keycloak.realmImport.grafanaClient` e o secret de `plataforma/keycloak/grafana`
(propriedade `client_secret`), lido pelo Keycloak (`keycloak.oidcClientSecrets`) e pelo Grafana
(`grafana.externalSecrets.oidcClient` e `envValueFrom`). O papel vem do grupo: `/admins/grafana`
(Admin), `/editors/grafana` (Editor) e `/viewers/grafana` (Viewer); com `role_attribute_strict`, quem
não está em nenhum deles é recusado. Dar acesso é incluir a pessoa no grupo, no realm. A conta local
continua valendo para quando o Keycloak estiver fora. Em produção o Keycloak é o institucional e o
Grafana usa só a conta local.

**Credencial do MinIO do Loki ou do Tempo:** apagar o caminho com `vault kv metadata delete -mount=plataforma-<amb>` (`minio/loki` ou
`minio/tempo`) no Vault, rodar de novo `provisionar-observabilidade.sh`, que gera a senha
nova e a reaplica no usuário do MinIO, forçar o ExternalSecret, conferir que o Secret
(`loki-s3-creds` ou `tempo-s3-creds`) já traz a credencial nova e só então reiniciar o StatefulSet do
componente, que lê a credencial por variável de ambiente só na subida. Entre o provisionamento e o
reinício, o componente não grava no bucket.

### 7.4 Retenção e volume

| Sinal | Retenção | Onde fica |
|---|---|---|
| Métricas | 7 dias, limite de 8 GiB | PVC do Prometheus (10 GiB) |
| Logs | 168 horas | bucket `loki-chunks` |
| Traces | 72 horas | bucket `tempo-traces` |

O remote write das APIs .NET (runtime, HTTP e métricas próprias) soma da ordem de 5 mil séries
únicas, bem abaixo da capacidade do PVC. Se o PVC encher, o Prometheus descarta o bloco mais antigo
antes de cumprir os 7 dias: confira `prometheus_tsdb_storage_blocks_bytes` e aumente o PVC ou
reduza a retenção nos values do ambiente. O Loki e o Tempo só apagam o que passou da retenção; o
espaço no MinIO é liberado depois do `retention_delete_delay` (2 horas no Loki).

### 7.5 Alertas automáticos

Os alertas do Alertmanager vão por e-mail ao grupo `uniplus-alertas`, lido por quem opera o sistema.
O destinatário está em `alertasEmail.destinatario` de `platform/observability/prometheus/values.yaml`;
os values de HML e de produção, no repositório de implantação, não o sobrescrevem. Alertas críticos
se repetem a cada 4 horas e avisos a cada 12 horas, enquanto o problema durar.

O assunto traz o nome do alerta e o rótulo `cluster`, que os values de cada ambiente definem como
`uniplus-hml` ou `uniplus-prd`. Leia o grupo todos os dias.

## 8. Diagnóstico

- **ExternalSecret sem sincronizar:** `kubectl describe externalsecret <nome> -n <namespace>`. Causas comuns: Vault selado, caminho inexistente no KV do sistema, ou a store não atende o namespace (`spec.conditions` da `ClusterSecretStore`).
- **Sync do `external-secrets` recusado com `failed calling webhook ... no endpoints available`:** a validação prévia do ArgoCD chama o webhook antes de qualquer onda; numa instalação do zero ele ainda não existe e a store espera a onda 1, mas se o webhook já está registrado e o pod dele está fora do ar a validação falha. Esperar o `external-secrets-webhook` ficar pronto (`kubectl get pods -n external-secrets`) e sincronizar de novo.
- **Application `OutOfSync` depois de atualizar a tag:** esperado; revisar o diff e sincronizar à mão.
- **Pod sem subir por imagem:** conferir `imagePullSecrets` e, para as imagens do MinIO, a [seção 2.3](#23-imagens-do-minio).
- **Cliente recusa o certificado das VMs:** conferir permissões de `/etc/uniplus/tls` ([seção 2.2](#22-certificado)) e a validade com `openssl x509 -noout -dates`.
- **Migração do `uniplus-api-host` falhou:** ver o passo do primeiro sync na [seção 2.4](#24-bootstrap-ordem).

## 9. Instalação dos primeiros gestores de acessos

Num banco recém-criado ou recriado (por exemplo, quando uma versão troca as migrations) não há concessão
nenhuma: o token não concede acesso, e só a área do candidato funciona até que os dois primeiros **gestores de
acessos** sejam instalados ([ADR-0152](https://github.com/unifesspa-edu-br/uniplus-api/blob/main/docs/adrs/0152-governanca-das-concessoes-de-acesso.md)
do `uniplus-api`). Sem a instalação, nenhuma outra concessão pode ser pedida. Este procedimento vale para HML,
que tem Keycloak próprio (`uniplus-oidc-hml.unifesspa.edu.br`, realm `unifesspa`) e API em
`uniplus-api-hml.unifesspa.edu.br`. Em produção o Keycloak é o institucional, e quem o administra atribui o papel.

A instalação é feita por uma **conta executora**, que tem o papel de realm `uniplus-instalacao`. O papel só habilita
a instalação, só funciona enquanto **não há gestor de acessos ativo** e não concede mais nada.

### 9.1 Pré-condições

- Nenhum gestor de acessos ativo (`instalacao.ja_ha_gestor` se houver).
- **Dois gestores de acessos** com conta no realm `unifesspa`, e-mail institucional verificado e domínio aceito pela
  chave `Autorizacao:Instalacao:DominiosInstitucionais` da API (por igualdade exata). Conta com e-mail pessoal é
  recusada (`instalacao.gestores_invalidos`).
- **Conta executora** diferente dos dois gestores (`instalacao.executor_entre_gestores`), com e-mail institucional
  verificado: o código de confirmação vai só para esse e-mail, e a pessoa precisa ler a caixa durante o passo 3.
- **Documento de designação** em PDF (até 10 MB) e o **número do protocolo** dele (até 60 caracteres). Em teste, vale
  um PDF e um protocolo fictícios.
- Verificador de arquivos no ar: sem ele o passo 2 não termina.
- `jq` e `curl` na máquina de quem executa. O `contaId` de cada gestor é o id do usuário no Keycloak; o emissor é o
  `iss` do token da conta executora.

### 9.2 Atribuir o papel `uniplus-instalacao` (temporário)

Com o administrador do realm `master` do Keycloak do ambiente, atribuir o papel de realm `uniplus-instalacao`, **no realm
`unifesspa`** (o da API e da conta executora; no `master` o papel não vale), à conta executora, pelo console de administração (Usuários, Mapeamento de papéis) ou pela API de administração. Conferir que
mais ninguém o tem. O token da conta executora precisa ser **emitido depois** do papel: token anterior responde 403.
Peça um login novo.

### 9.3 Os quatro passos da API

O token da conta executora vale 5 minutos; renove-o pelo refresh token (30 minutos) em vez de refazer o login. Não
grave token em arquivo nem em histórico compartilhado. Cada chamada que grava leva um `Idempotency-Key` (UUID), novo para cada passo. Para repetir uma
chamada cuja resposta se perdeu, reenvie com a **mesma** chave: a API devolve a resposta guardada sem executar de novo.
Chave nova no passo 1 abandona a tentativa pendente e abre outra.

1. **Iniciar** (`POST /api/autorizacao/instalacao`): corpo com os dois gestores (`emissor`, `contaId`, `email`, `nome`),
   `numeroDoDocumento` e `tamanhoDoPdf`. Responde 201 com o `id` e a `urlDeEnvio` (PUT assinado, válido por 15 minutos).
2. **Enviar e confirmar o documento:** `PUT` do PDF na `urlDeEnvio` com `Content-Type: application/pdf`; o `ETag` vem
   no cabeçalho da resposta. Depois, `POST /api/autorizacao/instalacao/{id}/documento/confirmacao` com `{"etag": <ETag>}`.
   Consultar `GET /api/autorizacao/instalacao/{id}` até `situacao = documento_verificado` (segundos).
3. **Enviar o código:** `POST /api/autorizacao/instalacao/{id}/codigo`. O código de 2 horas chega ao e-mail da conta
   executora. Quem executa avisa a pessoa antes de disparar.
4. **Confirmar:** `POST /api/autorizacao/instalacao/confirmacao` com `{"codigo": "<código>"}`. Responde 204 e os dois
   gestores passam a valer. Cinco tentativas, uso único; esgotadas, recomeçar no passo 1.

### 9.4 Retirar o papel e apagar o token

Logo após o 204: remover o papel `uniplus-instalacao` da conta executora, conferir que nenhuma conta o tem, e apagar
qualquer arquivo temporário com token ou refresh token. O papel não volta a ser necessário enquanto houver gestor ativo.

### 9.5 Demais concessões

Os demais gestores de acessos, o Representante do controlador e o Encarregado de dados entram pelo fluxo de pedido e
aprovação da ADR-0152, pela tela de Configuração (`/acessos`), nesta ordem:

1. Um gestor publica o **termo de responsabilidade** (200 a 20.000 caracteres). Sem termo, o pedido de perfil protegido
   é recusado.
2. O pedido de perfil de governança leva o documento de designação em PDF, obrigatório, e o número do protocolo.
3. O beneficiário **aceita o termo**.
4. Um gestor aprova a etapa do gestor. Com dois gestores ativos, um não aprova o pedido do outro: o pedido de um em
   favor do outro espera um terceiro.
5. **Segunda etapa:** o pedido de perfil com permissão pessoal, identificadora ou sensível (o do Representante do
   controlador e o do Encarregado de dados, por exemplo) só vale depois de um Representante, diferente do solicitante,
   decidir a segunda etapa. O pedido segue pendente até lá. A exceção é a **primeira** designação de Representante,
   que dispensa a segunda etapa (ADR-0162), desde que não haja outro Representante vigente.
6. A mesma pessoa não acumula Representante e Encarregado de dados.

### 9.6 Conferir

Com a conta de cada pessoa que recebeu perfil, em token novo:

- `GET /api/profile/me` lista os perfis com o escopo (`instituicao`, sem prazo para gestor).
- `GET /api/autorizacao/permissoes/efetivas` lista as permissões efetivas do perfil.
- Com a permissão de administrar concessões, `GET /api/autorizacao/concessoes` lista as concessões ativas, com a
  origem (`instalacao` ou `pedido`).

Repetir a instalação responde `422 instalacao.ja_ha_gestor`: é o esperado.

### 9.7 Problemas comuns

| Sintoma | Causa provável |
|---|---|
| `403` no passo 1 | A conta executora não tem `uniplus-instalacao`, ou o token é anterior ao papel. |
| `422 instalacao.gestores_invalidos` | E-mail de gestor fora dos domínios aceitos, ou campo ausente. |
| `422 instalacao.email_nao_institucional` no passo 3 | E-mail da conta executora fora dos domínios aceitos, ou não verificado. |
| `422 instalacao.executor_entre_gestores` | A conta executora foi listada como gestor. |
| Passo 3 recusa com `instalacao.situacao_invalida` | O verificador ainda não deu o veredicto, ou não está no ar. |
| `422 instalacao.documento_invalido` | Arquivo que não é PDF, acima de 10 MB, ou `ETag` que não é o do PUT. |
| `422 instalacao.codigo_invalido` | Código errado, expirado (2 horas), já usado ou de outra instalação. |
| `503 registro_de_acesso.falha_ao_gravar` depois de instalar | O tópico `autorizacao_registros_de_acesso` não existe no Kafka do ambiente. |

Os códigos completos levam o prefixo `uniplus.autorizacao.`.

## 10. Escopos da API acadêmica no Keycloak institucional

A API acadêmica exige um token do Keycloak em toda chamada e decide o acesso pelos escopos que vêm na propriedade `scope` do token. Ela não confere o público do token (audiência); por isso o escopo é a única defesa dela, e só o cliente de serviço do Uni+ pode recebê-lo.

- `academico:leitura`: consultas (ofertas de curso, currículos e, depois, discentes).
- `academico:migracao`: importação de discentes.

**Quem executa:** a administração do Keycloak institucional (realm `unifesspa`, em `keycloak.unifesspa.edu.br`). Este repositório não altera a produção; o passo só é executado quando o líder técnico der a ordem. Antes de começar, faça o backup do realm, como em qualquer mudança nesse Keycloak, e mexa só nos itens abaixo (outros sistemas usam o mesmo realm).

**Homologação (já declarado no repositório):** os dois escopos e a ligação ao cliente estão em `apps/keycloak-replica/files/uniplus-realm.json`. Depois do merge, no pipeline do `uniplus-deploy`, o botão `hml:trocar-revisao-dos-charts` passa o HML para a revisão nova dos charts e o botão `hml:aplicar-configuracao:keycloak-replica` atualiza o componente; ao fim da atualização, o Job do `keycloak-config-cli` (gancho do chart `keycloak-replica`) aplica o arquivo ao realm. Repetir o botão não duplica escopo nem ligação. Nada se faz à mão no console do HML.

### 10.1 Passo na produção

1. No console administrativo do realm `unifesspa`, em **Client scopes**, crie o escopo `academico:leitura` com protocolo **OpenID Connect**, tipo **Nenhum** (nem "Padrão" nem "Opcional") e **Include in token scope** ligado. Repita para `academico:migracao`. Não crie mapeador de audiência nem outro mapeador.
2. Em **Clients**, abra `uniplus-api-selecao`, aba **Client scopes**, e adicione os dois escopos com o tipo **Default**. Mantenha os escopos que o cliente já tem. Não altere o segredo do cliente.
3. Não ligue os escopos a nenhum outro cliente nem à lista de escopos padrão ou opcionais do realm. Outro cliente só os recebe com pedido formal.

### 10.2 Conferência por token

O que a API acadêmica recebe é o token de acesso, então a conferência lê a propriedade `scope` de dentro dele (a parte do meio do token, decodificada sem validar a assinatura) e imprime só `azp` (o cliente que pediu o token) e `scope`. O token e o segredo nunca são impressos.

O segredo vem do Vault (`keycloak/uniplus-api-selecao`, propriedade `client_secret`, no KV `uniplus-prd`) ou do arquivo da administração. Ele é lido sem eco e vai ao `curl` pela entrada padrão, para não aparecer na lista de processos nem no histórico do terminal. A função desliga o rastreamento do shell (`set +x`) antes de ler o segredo, porque com o rastreamento ligado (`bash -x`, `set -x`) cada comando é escrito na tela com os valores já substituídos, e o segredo apareceria ali. Ela roda num subshell: as variáveis somem ao fim e o resultado devolvido é o do `curl` ou do Python, nunca o de um comando de limpeza.

```sh
EMISSOR=https://keycloak.unifesspa.edu.br/realms/unifesspa

conferir_token() (   # $1 = cliente; $2 (opcional) = escopos pedidos na requisição
  set +x             # rastreamento ligado mostraria o segredo na tela
  set -o pipefail    # a falha do curl ou do Python vira o resultado da função
  cliente="$1"; pedido="${2:-}"
  read -rs -p "Segredo de $cliente: " segredo; echo
  printf '%s' "$segredo" | curl -sS -X POST "$EMISSOR/protocol/openid-connect/token" \
    --data-urlencode grant_type=client_credentials \
    --data-urlencode client_id="$cliente" \
    --data-urlencode client_secret@- \
    ${pedido:+--data-urlencode "scope=$pedido"} \
    | python3 -I -c '
import base64, json, sys
try:
    resposta = json.load(sys.stdin)
except ValueError:
    print("resposta ilegível")
    sys.exit(3)
if "access_token" not in resposta:
    print("recusado:", resposta.get("error"))
    sys.exit(2)
carga = resposta["access_token"].split(".")[1]
carga += "=" * (-len(carga) % 4)
dados = json.loads(base64.urlsafe_b64decode(carga))
print("azp:", dados.get("azp"))
print("scope:", dados.get("scope"))
'
)

conferir_token uniplus-api-selecao; echo "resultado: $?"
```

Como ler cada resultado:

- **`resultado: 0`, `scope` com `academico:leitura` e `academico:migracao`:** é o esperado para o `uniplus-api-selecao`. Se faltar um dos dois, a ligação ao cliente não foi feita (passo 2 da seção 10.1).
- **`resultado: 0`, `scope` sem nenhum dos dois:** é o esperado para qualquer outro cliente, mesmo pedindo os dois escopos. Para o `uniplus-api-selecao`, é falha.
- **`recusado: invalid_scope` (resultado 2):** quando o outro cliente pede os escopos e o Keycloak recusa o pedido, também vale como «não traz»: o cliente não tem os escopos.
- **Qualquer outro resultado** (`recusado: invalid_client` ou `unauthorized_client`, que indicam segredo errado ou cliente sem permissão; erro de rede, com a mensagem do `curl`; `resposta ilegível`): a conferência não foi feita. Corrija a causa e repita; não conta como prova.

Para o outro cliente, repita com o segredo dele e os dois escopos no pedido: `conferir_token <outro-cliente> "academico:leitura academico:migracao"`. Se o `scope` do token trouxer qualquer um dos dois, o escopo foi ligado a esse cliente ou ao realm: desfaça a ligação e avise o líder técnico.

Para confirmar que o `uniplus-api-selecao` não perdeu o que já tinha:

- No console, antes do passo 10.1, anote a lista da aba **Client scopes** do cliente e, dentro dela, os mapeadores do escopo dedicado `uniplus-api-selecao-dedicated`. Depois do passo, a lista deve ser a mesma mais os dois escopos novos, e os mapeadores devem estar iguais.
- Pelo token, confira que o `scope` continua trazendo o que já trazia antes da mudança (por exemplo `email` e `profile`) e que o Geo e o registro de esquemas seguem aceitando o token do cliente.

## Revisão mensal da imagem do gerador de PDF

O Chromium embutido no Gotenberg é alvo frequente de falhas de segurança.
Todo mês, consulte as [versões do Gotenberg](https://github.com/gotenberg/gotenberg/releases)
e os avisos de segurança, escolha a versão corrigida e confira a variante
`chromium` no [registro de imagens](https://hub.docker.com/r/gotenberg/gotenberg/tags).

1. Obtenha o digest da variante escolhida no registro e confirme que corresponde
   à versão e às arquiteturas do cluster. Atualize `geradorPdf.image.digest`
   em `apps/gerador-pdf/values.yaml` e `appVersion` em seu `Chart.yaml`.
   Revise as opções da nova versão e passe pelo fluxo normal de revisão e
   implantação, primeiro em homologação.
2. Após implantar, confira a saúde pela API ou a partir de um pod autorizado:
   `curl -fsS http://gerador-pdf.uniplus.svc.cluster.local:3000/health`.
3. No mesmo pod autorizado, envie um HTML simples e confira o PDF gerado:

   ```sh
   printf '<html><body>Teste PDF</body></html>' > index.html
   curl -fsS -F files=@index.html \
     http://gerador-pdf.uniplus.svc.cluster.local:3000/forms/chromium/convert/html \
     -o teste.pdf
   file teste.pdf
   ```

   Confira que o resultado é um PDF válido e que seu conteúdo está correto.
   Se falhar, investigue os logs e reverta ao digest anterior pelo fluxo de
   implantação. Repita as verificações após a reversão.
