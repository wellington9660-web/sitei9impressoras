# GridProgressivoDuplo (MQL5 / MetaTrader 5)

EA de grid bidirecional: um grid **acima** do preço e outro **abaixo**, cada um com
níveis alternando venda/compra, lote e espaçamento crescentes, TP por ordem e
TP/SL por cesta.

## Instalação

1. Copie `GridProgressivoDuplo.mq5` para `MQL5/Experts/` da sua instalação do MT5
   (no MT5: Arquivo > Abrir pasta de dados).
2. Abra no MetaEditor e compile (F7). Precisa compilar sem erros antes de usar.
3. Teste no Testador de Estratégias **antes** de qualquer conta real.
4. A conta precisa ser **hedging**. Em conta netting (padrão na B3, por exemplo)
   compra e venda no mesmo ativo se anulam e o grid alternado não faz sentido.
   O EA recusa iniciar em netting, a menos que `PermitirContaNetting = true`.

## Como o grid é montado

Âncora = preço médio (bid+ask)/2 no momento da montagem.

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
```

Com os valores padrão (espaçamento 200, incremento 50, lote 0.01, incremento 0.01):

| Nível | Distância da âncora | Lote |
|-------|---------------------|------|
| 1     | 200 pts             | 0.01 |
| 2     | 450 pts             | 0.02 |
| 3     | 750 pts             | 0.03 |
| 4     | 1100 pts            | 0.04 |
| 5     | 1500 pts            | 0.05 |

O plano completo (distância e lote de cada nível e lote total do lado) sai no log
"Experts" quando o EA inicia. Confira antes de ligar.

## Inputs

**Grid acima / Grid abaixo** (mesmos campos para os dois lados):

- `MaxOrdens`: quantidade de níveis. No modo duplo cada nível tem 2 ordens.
- `LoteInicial`, `LoteIncremento`, `LoteMultiplicador`
- `Espacamento` (pontos), `EspacIncremento` (pontos), `EspacMultiplicador`
- `TP` e `SL` por ordem, em pontos (0 desliga). Ficam gravados na própria ordem,
  então o servidor executa mesmo com o terminal fechado.

**Estrutura**

- `ModoGrid`, `PrimeiraOrdem`
- `RearmarNiveis`: se true, quando um nível fecha no TP a pendente dele é reposta
  no mesmo preço, desde que o preço atual permita esse tipo de pendente. Se false,
  o grid só é remontado quando não sobrar nada.
- `ReiniciarAposFecharTudo`: se true, depois de zerar tudo (cesta ou todos os TPs)
  monta um grid novo no preço atual. Se false, o EA para.

**Cesta**

- `TP_Cesta`: soma do lucro flutuante das posições abertas (moeda da conta). Ao
  atingir, fecha todas as posições e apaga todas as pendentes do EA.
- `SL_Cesta`: mesma lógica para perda (0 desliga). Recomendo ligar.
- `CestaIncluiSwap`: soma swap no P/L. Comissão não entra na conta.

**Geral**

- `MagicBase`: o EA usa a faixa `MagicBase` até `MagicBase+799` para identificar
  lado, direção e nível de cada ordem. Não use outro EA nessa faixa no mesmo ativo.
- `Desvio`, `Comentario`, `PermitirContaNetting`.

## Comportamento em detalhes

- A âncora fica salva em variável global do terminal, então o EA retoma o grid
  existente depois de reiniciar o MT5.
- Um nível cuja pendente não pode ser colocada (preço já passou dele, ou está dentro
  do stops level da corretora) é pulado, com aviso no log.
- `FecharTudo` tenta até 5 vezes. Se a corretora rejeitar, fica no log.

## Riscos (leia)

- É um grid com martingale dos dois lados. Em tendência forte, as ordens
  contra-tendência (sell limit acima / buy limit abaixo) vão sendo acionadas com
  lotes cada vez maiores. O lado a favor fecha no TP e sai; o lado contra acumula.
- Sem `SL_Cesta` e sem SL por ordem, a perda potencial é o saldo da conta.
- Lote máximo da corretora corta a progressão silenciosamente (o EA normaliza).
- Teste primeiro em backtest com dados de tick reais e em conta demo.
