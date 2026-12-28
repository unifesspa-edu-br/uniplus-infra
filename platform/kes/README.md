# kes

KES (Key Encryption Service) do MinIO para o SSE-KMS dos arquivos do candidato e dos termos das bancas
([ADR-0146](https://github.com/unifesspa-edu-br/uniplus-api/blob/main/docs/adrs/0146-cifra-e-verificacao-dos-arquivos-do-candidato-no-armazenamento.md)
do uniplus-api, issue `uniplus-infra#682`).

## Como funciona

```text
MinIO (host, systemd) ──mTLS :7373 (hostPort)──▶ KES (pod) ──Kubernetes auth──▶ Vault
                                                              KV plataforma-<amb>/kes-keystore/*  (chaves mestras, cifradas)
                                                              plataforma-<amb>-transit/uniplus-kes-kek (cifra cada chave)
```

- As chaves mestras `uniplus-arquivos-candidato` e `uniplus-documentos-das-bancas`
  ficam no KV de plataforma do ambiente (`plataforma-<amb>`, prefixo exclusivo
  `kes-keystore`), cifradas pela chave Transit `uniplus-kes-kek`. Cada objeto recebe uma chave de dados própria.
- O KES autentica no Vault pela ServiceAccount `kes` (namespace `kes`), na role
  `kes`, com política mínima.
- Duas identidades na política do KES:
  - `minio`: `generate`, `decrypt` e `bulk/decrypt` das chaves configuradas, mais `/v1/status` e a listagem restrita a elas;
  - `provisioner`: só cria e descreve as chaves configuradas. A chave de API dela nunca
    vai ao MinIO.
- Cache de 30 s (`any`) e sem cache offline: o Vault selado ou a chave revogada
  derrubam a leitura e a gravação em segundos (falha fechada).

## O que o chart não faz

Escrever no Vault. A chave Transit, a política, a role, o certificado do servidor
e as identidades são criados por
`scripts/servicos-no-host/provisionar-verificacao.sh`; o ExternalSecret
do chart lê o resultado em `kes/server` e
`kes/identities`.

## Valores principais

| Chave | Descrição |
|---|---|
| `kes.enabled` | Liga o chart (default `false`). |
| `kes.vault.address` | URL HTTPS do Vault pelo nome do certificado (resolvido para o Service pelo CoreDNS). Obrigatório quando ligado. |
| `kes.vault.transitEngine` | Mount Transit de plataforma (`plataforma-<amb>-transit`). Obrigatório quando ligado. |
| `kes.hostPort` | Porta em que o MinIO alcança o KES (7373). |
| `kes.keyName` | Chave mestra dos arquivos do candidato (`uniplus-arquivos-candidato`). |
| `kes.outrasChaves` | Demais chaves mestras, com as mesmas permissões (`uniplus-documentos-das-bancas`). |
| `kes.cache.*` | Expiração do cache (disponibilidade x revogação). |
| `kes.networkPolicy.hostCidrs` | Origens do host autorizadas no hostPort. |

Operação e provisionamento: `docs/RUNBOOKS.md`
