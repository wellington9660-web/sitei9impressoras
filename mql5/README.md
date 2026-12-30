# GridProgressivoDuplo v2 (MQL5 / MetaTrader 5)

EA de grid bidirecional que **acompanha o preço** e mantém uma **ordem de cobertura**
contra o lado exposto. Dois grids, um acima e um abaixo do preço, com níveis
alternando venda/compra, lote e espaçamento crescentes, TP por ordem e TP/SL por cesta.

## Instalação

1. Copie `GridProgressivoDuplo.mq5` para `MQL5/Experts/` da sua instalação do MT5
   (no MT5: Arquivo > Abrir pasta de dados).
2. Abra no MetaEditor e compile (F7). Precisa compilar sem erros antes de usar.
3. Teste no Testador de Estratégias **antes** de qualquer conta real.
4. A conta precisa ser **hedging**. Em conta netting (padrão na B3, por exemplo)
   compra e venda no mesmo ativo se anulam e nem o grid alternado nem a cobertura
   funcionam. O EA recusa iniciar em netting, a menos que `PermitirContaNetting = true`.

## Como funciona

### Grid

Cada lado tem sua própria âncora. Nível `n` fica a `distância_n` pontos da âncora.

| Lado   | Direção do nível | Tipo de ordem pendente |
|--------|------------------|------------------------|
| Acima  | compra           | Buy Stop               |
| Acima  | venda            | Sell Limit             |
| Abaixo | compra           | Buy Limit              |
| Abaixo | venda            | Sell Stop              |

Modo `GRID_ALTERNADO` (padrão): nível 1 venda, nível 2 compra, nível 3 venda...
(`PrimeiraOrdem` inverte). Modo `GRID_DUPLO`: cada nível tem uma compra e uma venda.

Progressões, nível a nível:

```
espaçamento_k = espaçamento_(k-1) × EspacMultiplicador + EspacIncremento
lote_k        = lote_(k-1)        × LoteMultiplicador  + LoteIncremento
distância_n   = espaçamento_1 + ... + espaçamento_n
```

Com os valores padrão (espaçamento 200, incremento 50, lote 0.01, incremento 0.01):

| Nível | Distância da âncora | Lote |
|-------|---------------------|------|
| 1     | 200 pts             | 0.01 |
| 2     | 450 pts             | 0.02 |
| 3     | 750 pts             | 0.03 |
| 4     | 1100 pts            | 0.04 |
| 5     | 1500 pts            | 0.05 |

### Acompanhamento do preço

A âncora de cima **só desce** e a âncora de baixo **só sobe**, sempre em direção ao
preço, em passos de `PassoAcompanhamento` pontos. Resultado: o nível 1 de cada lado
nunca fica a mais de `Espacamento` pontos do preço. Quando o preço sobe, o grid de
baixo sobe junto e o de cima fica parado esperando ser atingido. Quando cai, o
contrário. As pendentes são movidas com modificação de ordem, não apagadas.

Por que não acompanhar nos dois sentidos: se as pendentes fugissem do preço, nunca
seriam atingidas.

Um nível cuja posição fechou no TP é reposto (`RearmarNiveis`), desde que o preço
atual ainda permita aquele tipo de pendente naquele lugar.

### Cobertura do lado perdedor

Enquanto houver posição aberta, existe **uma** ordem stop de cobertura:

- Lado perdedor = direção com **mais lotes abertos**. É o lado que perde se o preço
  andar contra. Em empate, a direção com menor P/L.
- Cobertura = stop na direção oposta, além do preço: Buy Stop acima se o lado
  perdedor é venda, Sell Stop abaixo se é compra.
- Lote da cobertura = `lotesPerdedor × CoberturaMultiplicador + CoberturaIncremento − lotesDoLadoDaCobertura`.
  Assim, quando ela dispara, o lado da cobertura passa a ter mais lotes que o perdedor.
- Distância = espaçamento do nível `k` do lado onde ela fica, onde `k` é o número da
  cobertura na sequência. Com espaçamento progressivo, a zona vai alargando.
- A cobertura **não** acompanha o preço. Fica onde foi colocada até disparar ou até a
  exposição mudar (aí o lote é recalculado; o preço é mantido quando possível).
- Cada cobertura que dispara vira posição com TP próprio e entra na cesta.
- `CoberturaMaxOrdens` limita a sequência. Depois disso, não há mais cobertura.

Exemplo com os padrões: venda 0.01 abre. Cobertura 1 = Buy Stop 0.02 a 200 pts
acima. Dispara: compra 0.02 vs venda 0.01, lado exposto agora é compra. Cobertura 2 =
Sell Stop 0.02 a 250 pts abaixo (lotes venda ficam 0.03 > 0.02). E assim por diante.

`GridDuranteCobertura = false` apaga as pendentes do grid enquanto houver posição
aberta e deixa só a cobertura trabalhar. O grid volta quando zerar tudo. Leia a seção
de riscos antes de decidir.

### Cesta

`TP_Cesta` soma o lucro flutuante de todas as posições do EA (grid + coberturas). Ao
atingir, fecha todas as posições e apaga todas as pendentes. `SL_Cesta` faz o mesmo
para perda. Comissão não entra na soma.

## Inputs

**Grid acima / Grid abaixo**: `MaxOrdens` (0 a 99), `LoteInicial`, `LoteIncremento`,
`LoteMultiplicador`, `Espacamento`, `EspacIncremento`, `EspacMultiplicador`, `TP`, `SL`
(pontos, 0 desliga). O espaçamento do lado também é usado pela cobertura daquele lado.

**Estrutura**: `ModoGrid`, `PrimeiraOrdem`, `RearmarNiveis`, `ReiniciarAposFecharTudo`.

**Acompanhamento**: `AcompanharPreco`, `PassoAcompanhamento` (pontos).

**Cobertura**: `CobrirLadoPerdedor`, `CoberturaMultiplicador` (≥ 1), `CoberturaIncremento`,
`CoberturaMaxOrdens` (1 a 98), `GridDuranteCobertura`. Para o lote ser de fato maior,
multiplicador > 1 ou incremento > 0; o EA recusa iniciar se os dois forem neutros.

**Cesta**: `TP_Cesta`, `SL_Cesta`, `CestaIncluiSwap`.

**Geral**: `MagicBase` (faixa `MagicBase` até `MagicBase+799`, não use outro EA nessa
faixa no mesmo ativo), `Desvio`, `PermitirContaNetting`, `Comentario`.

## Detalhes operacionais

- Âncoras ficam em variáveis globais do terminal. O EA retoma o grid após reiniciar o MT5.
- Pendente que não pode ser colocada (preço já passou, ou dentro do stops level) é
  pulada em silêncio e tentada de novo quando o preço permitir.
- Volume de pendente não pode ser modificado no MT5. Quando o lote precisa mudar, o EA
  apaga e recoloca.
- O plano de níveis sai no log "Experts" ao iniciar. Confira antes de ligar.

## Riscos (leia)

- **O grid alternado contradiz a cobertura.** Numa alta forte, as vendas dos níveis
  superiores (Sell Limit) vão disparando e engordando o lado perdedor com lotes
  crescentes, enquanto a cobertura corre atrás. Se a prioridade é "sempre cobrir o
  perdedor", use `GridDuranteCobertura = false`, que transforma o EA num hedge de
  recuperação puro, com o grid só como gatilho de entrada.
- **Hedge com lote maior não elimina perda, ele a adia.** A cada cobertura você paga
  spread de novo e a exposição líquida alterna de lado. Num mercado lateral dentro da
  zona de cobertura, as ordens disparam alternadamente e a perda acumula até
  `CoberturaMaxOrdens` ou `SL_Cesta`. Esse é o cenário que quebra esse tipo de EA.
- Sem `SL_Cesta` e sem SL por ordem, a perda potencial é o saldo da conta.
- Lote máximo da corretora corta a progressão silenciosamente.
- Backtest em período lateral calmo vai parecer ótimo. Teste em período com tendência
  forte e em período lateral com volatilidade alta, com ticks reais, e olhe o rebaixamento
  máximo, não o lucro.
