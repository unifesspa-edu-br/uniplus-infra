# unifesspa-academico

![Version: 0.1.0](https://img.shields.io/badge/Version-0.1.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 0.1.0](https://img.shields.io/badge/AppVersion-0.1.0-informational?style=flat-square)

API acadêmica da UNIFESSPA. O chart inicia desabilitado; a implantação de homologação fornece os values no repositório `disi/uniplus-deploy`.

Antes de habilitar, configure o host das bases, o emissor HTTPS do realm sem barra final e os CIDRs de saída. A store `uniplus` deve acessar os caminhos `academico/bancos-leitura` e `harbor/leitura-cluster`, com propriedades `username` e `password`, gravadas pelo operador. O robô do Harbor deve ter apenas permissão de leitura. A credencial de leitura das bases deve ter somente permissão de leitura. Para habilitar a escrita, configure `bancos.escrita.enabled` e o caminho `academico/bancos-escrita` com `username` e `password` gravados pelo operador. Em homologação, os dois caminhos das bases podem ter o mesmo valor; em produção, use usuários próprios de leitura e de escrita.

O ExternalSecret monta as conexões de leitura para `sigaa` e `sistemas_comum`, com `default_transaction_read_only=on`. A escrita é opcional e desabilitada por padrão; suas conexões usam um Secret separado e não incluem essa opção por padrão. A API recebe as conexões por referências a Secret. A entrada é limitada aos clientes internos configurados; a saída permite DNS, PostgreSQL e HTTPS para o Keycloak. As sondas usam `/health/live` e `/health/ready` na porta 8080.

**Homepage:** <https://github.com/unifesspa-edu-br/uniplus-infra>

## Maintainers

| Name | Email | Url |
| ---- | ----- | --- |
| CTIC UNIFESSPA |  |  |

## Source Code

* <https://github.com/unifesspa-edu-br/uniplus-infra>
* <https://gitlab.unifesspa.edu.br/disi/unifesspa-academico>

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| commonLabels | object | labels Uni+ e API | Labels comuns dos recursos |
| unifesspaAcademico.enabled | bool | `false` | Habilita os recursos |
| unifesspaAcademico.image | object | Harbor institucional, tag `0.1.0` | Imagem, política de pull e digest opcional |
| unifesspaAcademico.imagePullSecrets | list | `[]` | Secrets adicionais para pull |
| unifesspaAcademico.replicas | int | `1` | Número de réplicas |
| unifesspaAcademico.resources | object | requests 100m/256Mi, limits 1000m/512Mi | Recursos do container |
| unifesspaAcademico.serviceAccount | object | cria ServiceAccount | Conta do pod |
| unifesspaAcademico.aspnet | object | Production, porta 8080 | Configuração ASP.NET |
| unifesspaAcademico.bancos.host | string | `""` | Host obrigatório das bases |
| unifesspaAcademico.bancos.port | int | `5432` | Porta PostgreSQL |
| unifesspaAcademico.bancos.baseSigaa | string | `"sigaa"` | Nome da base SIGAA |
| unifesspaAcademico.bancos.baseSistemasComum | string | `"sistemas_comum"` | Nome da base comum |
| unifesspaAcademico.bancos.tempoLimiteComandoSegundos | int | `30` | Limite de execução dos comandos |
| unifesspaAcademico.bancos.escrita.enabled | bool | `false` | Habilita conexões de escrita |
| unifesspaAcademico.bancos.escrita.opcoes | string | `""` | Opções PostgreSQL para escrita |
| unifesspaAcademico.externalSecrets.bancosEscrita | object | `academico/bancos-escrita`, `username`, `password` | Caminho e propriedades da credencial de escrita |
| unifesspaAcademico.oidc.issuer | string | `""` | URL HTTPS obrigatória do realm, sem barra final |
| unifesspaAcademico.externalSecrets | object | habilitado, store `uniplus` | Caminhos e propriedades dos segredos das bases e do Harbor |
| unifesspaAcademico.networkPolicy.enabled | bool | `true` | Habilita a política de rede |
| unifesspaAcademico.networkPolicy.clientesInternos | list | namespace `uniplus`, app `uniplus-api-host` | Clientes autorizados por namespace e nome |
| unifesspaAcademico.networkPolicy.bancosCIDR | string | `""` | CIDR obrigatório do servidor das bases |
| unifesspaAcademico.networkPolicy.bancosPort | int | `5432` | Porta de saída PostgreSQL |
| unifesspaAcademico.networkPolicy.oidcIssuerCIDR | string | `""` | CIDR obrigatório do Keycloak |
| unifesspaAcademico.networkPolicy.oidcIssuerPort | int | `443` | Porta HTTPS do Keycloak |
| unifesspaAcademico.startupProbe | object | 30 falhas, período 5s | Sonda de inicialização |
| unifesspaAcademico.livenessProbe | object | período 10s | Sonda de vida |
| unifesspaAcademico.readinessProbe | object | período 10s | Sonda das duas bases |
| unifesspaAcademico.podSecurityContext | object | usuário sem privilégio, RuntimeDefault | Segurança do pod |
| unifesspaAcademico.containerSecurityContext | object | sem privilégio, raiz somente leitura | Segurança do container |
