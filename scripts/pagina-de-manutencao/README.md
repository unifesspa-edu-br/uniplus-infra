# Página de manutenção

Durante uma parada, mostra a página ao público e recusa as chamadas à API. A equipe, nas VPN administrativas do CTIC ou
nos endereços informados em `EQUIPE`, continua usando o sistema. Não exige versão nova da web nem da API.

| Endereço | Público | Equipe |
|---|---|---|
| Portal, Seleção, Configuração, Ingresso e a raiz do site | página, com código 503 | normal |
| `/api` | recusa em JSON, com código 503 | normal |
| `/acervo` (documentos publicados), `/openapi` e o login | normal | normal |

A página é servida por dois pods próprios, `pagina-de-manutencao`, no namespace `uniplus`. Eles usam a imagem do
Portal que já está na máquina, só pelo nginx que ela traz. A rota tem prioridade maior que as demais.

## Usar

O `kubectl` roda na máquina do K3s, por SSH. `FORA` é uma máquina fora da rede da universidade, para conferir o que o
público recebe.

```bash
export VM=usuario@maquina-do-k3s FORA=usuario@maquina-de-fora
cd scripts/pagina-de-manutencao

RETORNO=2030-01-15T12:00:00-03:00 ./manutencao.sh hml preparar          # antes; nenhuma rota muda
CONFIRMA="fechar o acesso em hml" REABRE=20 ./manutencao.sh hml fechar  # começa a manutenção
./manutencao.sh hml ver                                                 # o que cada um recebe
./manutencao.sh hml abrir                                               # termina; é também a volta atrás
./manutencao.sh hml retirar                                             # apaga a página
```

- **Trocar a previsão de retorno sem reabrir:** rodar `preparar` de novo com outro `RETORNO`. Os pods são trocados um a
  um.
- **Reabertura automática:** `REABRE` em minutos serve para ensaio. Quando há trabalho no banco, usar `REABRE=nunca`: uma
  reabertura no meio de uma restauração deixaria entrar inscrição que se perderia. Nesse caso, combinar antes quem roda
  `abrir`.
- **A reabertura automática é só uma ajuda:** ela se perde se a máquina reiniciar e não avisa se falhar. Conferir sempre
  com `ver`.
- **Quem continua entrando:** as VPN administrativas e os endereços de `EQUIPE`, por exemplo
  `EQUIPE="200.139.48.10/32"`. O endereço de cada pessoa se confere antes, no registro de acesso do Traefik.
- **Se `fechar` não funcionar em 60 segundos**, o script desfaz sozinho e avisa. Se a conexão cair no meio, tratar o acesso
  como fechado e rodar `abrir`.
- **Se o script não puder ser usado para abrir**, na máquina do K3s:
  `sudo kubectl -n uniplus delete ingressroute pagina-de-manutencao`. Uma reabertura automática que sobre não atinge outro
  fechamento: ela só apaga a rota do fechamento que a criou.

## O que saber

- **ArgoCD:** estes recursos não pertencem a nenhuma Application. A sincronização não os cria, não os altera e não os
  apaga, nem acusa diferença. Por isso ninguém reabre o acesso por engano, e ninguém o reabre se for esquecido.
- **Não implantar versão durante a manutenção:** a conferência final do pipeline consulta os endereços públicos.
- **Tela já aberta:** a web chama a API direto e recebe o 503. O que não foi salvo se perde ao recarregar.
- **Login:** continua funcionando. Quem termina de entrar durante a manutenção volta para a página. O botão «Tentar de
  novo» leva a `/portal/`, sem o código de login já usado.
- **A rede da universidade é bloqueada como o público**, porque nela também há candidatos. Uma inscrição feita durante o
  trabalho no banco se perderia se fosse preciso voltar à cópia.
