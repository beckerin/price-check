# Price Check

O histórico de preços de um item no Market do Wartale, sem sair do jogo: passe o mouse sobre o item, aperte **Ctrl + D** e veja por quanto ele foi vendido, em **gold** ou em **coins**. O addon reconhece o aging, o mix e os sockets da sua cópia do item.

Versão atual: **0.1.0**

---

## Sumário

- [Instalação](#instalação)
- [Primeiros passos](#primeiros-passos)
- [A janela](#a-janela)
- [Ctrl + D](#ctrl--d)
- [Busca pelo nome](#busca-pelo-nome)
- [Aging, mix e sockets](#aging-mix-e-sockets)
- [De onde vêm os preços](#de-onde-vêm-os-preços)
- [Comandos](#comandos)
- [Problemas comuns](#problemas-comuns)
- [Desativar ou desinstalar](#desativar-ou-desinstalar)
- [Licença e créditos](#licença-e-créditos)

---

## Instalação

A pasta do addon **precisa se chamar `pricecheck`**. Com outro nome o jogo não carrega o addon.

**Baixando o ZIP**

1. Na página do [repositório](https://github.com/beckerin/price-check), clique em **Code** e depois em **Download ZIP**.
2. Extraia o arquivo.
3. Renomeie a pasta extraída para `pricecheck`.
4. Coloque a pasta em `addons`, dentro da pasta do jogo.

**Usando o git**

Dentro da pasta `addons` do jogo (o `pricecheck` no fim dá o nome certo à pasta):

```
git clone https://github.com/beckerin/price-check.git pricecheck
```

O resultado deve ser este:

```
Wartale\
  addons\
    pricecheck\
      pricecheck.toc
      pricecheck.lua
      pricecheck.uiml
      pricecheck.uiss
      ...
```

**Ligue os addons no jogo:** a opção **Enable AddOns**, nas configurações (General → Personalization), vem desligada. Depois entre com um personagem. Se o jogo já estava aberto, digite `/reload` no chat.

**Atualizando:** substitua a pasta pela versão nova (ou rode `git pull` dentro dela) e digite `/reload`. As configurações são mantidas.

---

## Primeiros passos

1. Passe o mouse sobre um item da sua bolsa, ou que você esteja usando, e aperte **Ctrl + D**.
2. A janela abre com o preço mediano e as últimas vendas.
3. Escolha **Gold** ou **Coins** e o período.
4. Arraste a janela pela barra de título para onde quiser.

Para um item que você não tem, digite **`/pc`** e o nome dele.

Os textos do addon estão em **inglês**.

---

## A janela

| Parte | O que mostra |
|---|---|
| Título | o item pesquisado, com o aging e o mix |
| **Gold** / **Coins** | a moeda das vendas; as duas nunca são misturadas |
| **7 days** / **30 days** / **All** | o período |
| **Age**, **Mix**, **Socket**, **Ext.** | [o que diferencia uma cópia da outra](#aging-mix-e-sockets) |
| **Median** | o preço mediano do período |
| **Min**, **Max**, **sold** | o menor preço, o maior e quantas vendas houve |
| Lista | as 5 vendas mais recentes, com data e preço |

A moeda e o período ficam salvos, e também a posição para onde você arrastar a janela. O **Ctrl + D** abre a janela ao lado do item, sem mudar a posição salva.

---

## Ctrl + D

Com o mouse sobre um item da bolsa ou equipado, o atalho pesquisa **exatamente aquela cópia**: aging, mix, sockets e pedras já vêm preenchidos.

- Funciona também com itens **linkados no chat**. Se houver cópias diferentes do mesmo item nas últimas mensagens, o addon usa a mais recente e avisa no chat.
- O atalho não dispara enquanto você digita no chat.
- Se o addon não conseguir ler os dados da cópia, como pode acontecer com itens que não são seus, o título mostra **(details not read)** e o preço é o do item simples.

---

## Busca pelo nome

`/pc phantom armor` pesquisa o item simples, sem aging, mix ou sockets. Ajuste o que quiser na janela.

Alguns itens têm um `+N` no próprio nome, como **Triadic Earrings +2**. O addon procura primeiro o nome completo. Se nenhuma loja anunciar um item assim, ele tira o `+N` e avisa no chat:

| Você digita | O que ele busca |
|---|---|
| `/pc triadic earrings +2` | Triadic Earrings +2 |
| `/pc phantom armor +15` | Phantom Armor, sem aging |

Um item só pode ser achado pelo nome **enquanto alguma loja o anuncia**. Depois de achado uma vez, ele fica salvo. Se o nome não for exato, nomes parecidos aparecem no chat.

---

## Aging, mix e sockets

| Linha | Como usar |
|---|---|
| **Age** | os botões `-5`, `-1`, `+1` e `+5` |
| **Mix** | clique para abrir a lista, role com a roda do mouse e clique no mix |
| **Socket** e **Ext.** | escolha a cor do socket e depois a pedra: `-` (vazio), `+3`, `+9` ou `+15` |

As cores dos sockets:

| Cor | Socket |
|---|---|
| Cinza, com um `x` | nenhum |
| Vermelho | Ruby |
| Azul-claro | Aquamarine |
| Verde | Emerald |
| Laranja | Topaz |
| Roxo | Amethyst |
| Várias cores | Prismatic |

Passe o mouse em uma cor para ver o nome.

- Um item com mix não tem aging: escolher um zera o outro.
- As linhas que não servem para o item ficam escondidas. Brincos, por exemplo, não mostram Age nem Mix.

---

## De onde vêm os preços

Da API oficial do Wartale, com as vendas do Market no jogo principal.

- Só contam as vendas com **o mesmo aging, mix, sockets e pedras**. Uma combinação rara pode não ter nenhuma. Nesse caso, tente **All**, a outra moeda, ou tire a pedra.
- Os atributos do item **não** são separados: a mediana mistura cópias boas e ruins.
- Preços muito fora do normal são descartados pela própria API.
- **All** começa em 01/10/2025.
- As datas estão no horário do servidor do jogo.

---

## Comandos

`/pricecheck` faz o mesmo que `/pc`.

| Comando | O que faz |
|---|---|
| **Ctrl + D** | pesquisa o item sob o mouse |
| `/pc` | mostra a lista de comandos |
| `/pc <nome do item>` | pesquisa um item pelo nome |
| `/pc show` | mostra a janela |
| `/pc hide` | esconde a janela |
| `/pc debug` | copia os dados do último item apontado, para relatar um problema |

---

## Problemas comuns

**O addon não aparece.** Confira se **Enable AddOns** está ligado nas configurações do jogo, se a pasta se chama `pricecheck` e se o arquivo `pricecheck.toc` está direto dentro dela. Digite `/addons` para ver o estado dele e, se estiver desativado, `/addons enable pricecheck` seguido de `/reload`.

**Aparece "The web API refused access".** O servidor só libera a API para contas que têm um personagem de nível 152 ou mais. O nível exigido é definido pelo servidor e pode mudar; o addon não tem como contornar.

**Aparece "No sales for gold in this period" (ou "coins").** Ninguém vendeu essa combinação exata nessa moeda e nesse período. Veja [De onde vêm os preços](#de-onde-vêm-os-preços).

**Aparece "Not found" ou "No exact match".** Nenhuma loja está anunciando um item com esse nome agora. Confira o nome, em inglês, ou tente mais tarde.

**Aparece "The mixes of this kind of item aren't known".** O addon ainda não conhece esse tipo de item. Relate o código que aparece na mensagem e o nome do item.

**O item veio com o aging, o mix ou o socket errado.** Aperte **Ctrl + D** sobre ele, digite `/pc debug` e cole o texto copiado em uma [issue](https://github.com/beckerin/price-check/issues). O texto traz os dados daquele item, das outras cópias dele na sua bolsa e a lista de mixes. Se nenhuma cópia for achada, traz também um outro item da bolsa como exemplo.

---

## Desativar ou desinstalar

- Desativar: `/addons disable pricecheck` e depois `/reload`.
- Desinstalar: apague a pasta `addons\pricecheck`.

Os dados ficam na pasta de dados do jogo, em `save\addons\<sua conta>`. Apague este arquivo se quiser removê-lo também:

- `SavedVariables\pricecheck.lua`: opções, posição da janela, itens já achados pelo nome e o último diagnóstico.

---

## Licença e créditos

O código é livre, sob a [licença MIT](LICENSE): você pode usar, editar, republicar e criar outros addons a partir dele. Só precisa manter o aviso de copyright e o texto da licença.

Este é um addon da comunidade, não um produto oficial do Wartale.

- Autor: Diego Paiva.
- Partes do código vêm do [Boss Timers](https://github.com/taoalu/bosstimers), de taoalu e contribuidores (MIT).
