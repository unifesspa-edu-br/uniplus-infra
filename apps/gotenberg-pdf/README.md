# gotenberg-pdf

Serviço interno que converte HTML em PDF com o Chromium do Gotenberg. O chart
vem desligado; use `gotenbergPdf.enabled: true` para habilitá-lo. O Service
interno tem endereço `gotenberg-pdf.<namespace>.svc.cluster.local:3000`.
São duas réplicas, sem autoescala, com pelo menos uma disponível durante
interrupções voluntárias. A imagem 9.10.3 está fixada por digest.

A política de rede aceita entrada somente dos pods da API no namespace
`uniplus` e não permite saída, inclusive DNS. O seletor é configurável em
`gotenbergPdf.networkPolicy.clientPodSelector` e deve ser conferido contra
`apps/uniplus-api-host`: o valor padrão do chart da API é
`app.kubernetes.io/name: uniplus-api-host`, mas `nameOverride` pode alterá-lo.
A proteção depende de um provedor de rede que aplique NetworkPolicy; outras
políticas que selecionem os mesmos pods podem ampliar o acesso.

O contêiner usa raiz somente para leitura e `/tmp` gravável para os arquivos
temporários e o diretório de usuário do Chromium. As verificações de saúde
usam `GET /health`.

## Opções do serviço

- `--api-timeout=180s`: limita o tempo de cada pedido.
- `--api-body-limit=16MB`: limita o tamanho do pedido.
- `--api-disable-download-from`: impede buscar arquivos por `downloadFrom`.
- `--api-enable-debug-route=false`: desliga a rota de depuração `/debug`.
- `--webhook-disable`: impede chamadas de retorno por webhook.
- `--chromium-disable-javascript`: desliga JavaScript nas páginas.
- `--chromium-deny-private-ips` e `--chromium-deny-public-ips`: recusam
  endereços privados e públicos nas buscas do navegador.
- `--chromium-max-concurrency=2`: limita conversões simultâneas por réplica.
- `--chromium-max-memory=3GB`: reinicia o Chromium e retorna 503 se ele
  ultrapassar esse limite, antes do limite de 4Gi do contêiner.
- `--chromium-restart-after=100`: reinicia o navegador após 100 conversões.

A versão 9.10.3 não oferece opção para desligar apenas
`/forms/chromium/convert/url`: `--chromium-disable-routes` também desliga a
conversão de HTML. Por isso a rota fica bloqueada, não desligada: as duas
opções de recusa de endereços (privados e públicos) e a saída de rede vazia
impedem que ela alcance qualquer destino.

A API só alcança o serviço se o chart dela liberar a saída:
`uniplusApiHost.networkPolicy.geradorPdf.namespace` (e `port: 3000`).

A revisão mensal da imagem está em [RUNBOOKS](../../docs/RUNBOOKS.md).
