//+------------------------------------------------------------------+
//|                                          GridProgressivoDuplo.mq5 |
//|                                                                  |
//|  v2: grid bidirecional que ACOMPANHA o preço + ordem de          |
//|      COBERTURA que sempre fica contra o lado exposto, com lote   |
//|      maior.                                                      |
//|                                                                  |
//|  - Grid ACIMA e ABAIXO do preço, níveis alternados venda/compra  |
//|    (ou duplos), lote e espaçamento progressivos.                 |
//|  - Cada lado do grid tem sua âncora, que só anda EM DIREÇÃO ao   |
//|    preço (ratchet): o nível 1 fica sempre a até "Espacamento"    |
//|    pontos do preço. Pendentes são movidas com OrderModify.       |
//|  - Cobertura: enquanto houver posição aberta, existe UMA ordem   |
//|    stop contra o lado exposto (lado com mais lotes), com lote    |
//|    = lotesPerdedor x Mult + Inc - lotesDoLadoDaCobertura.         |
//|  - TP (e SL opcional) por ordem; TP (e SL opcional) por CESTA.   |
//|                                                                  |
//|  Requer conta HEDGING.                                           |
//+------------------------------------------------------------------+
#property copyright   "Uso próprio"
#property version     "2.00"
#property description "Grid acima/abaixo que acompanha o preço, níveis alternados,"
#property description "lote e espaçamento progressivos, cobertura do lado exposto,"
#property description "TP por ordem e TP/SL por cesta."

#include <Trade\Trade.mqh>

//+------------------------------------------------------------------+
//| Enumerações                                                      |
//+------------------------------------------------------------------+
enum ENUM_MODO_GRID
  {
   GRID_ALTERNADO = 0, // Alternado: nível 1 venda, nível 2 compra, nível 3 venda...
   GRID_DUPLO     = 1  // Duplo: UMA compra E UMA venda em cada nível
  };

enum ENUM_PRIMEIRA_ORDEM
  {
   PRIMEIRA_VENDA  = 0, // Nível 1 = venda (depois compra, venda, ...)
   PRIMEIRA_COMPRA = 1  // Nível 1 = compra (depois venda, compra, ...)
  };

//+------------------------------------------------------------------+
//| Inputs                                                           |
//+------------------------------------------------------------------+
input group "====== GRID ACIMA DO PRECO ======"
input int    AcimaMaxOrdens          = 5;     // Qtd. máxima de níveis acima (0-99)
input double AcimaLoteInicial        = 0.01;  // Lote do 1º nível
input double AcimaLoteIncremento     = 0.01;  // Lote SOMADO a cada nível
input double AcimaLoteMultiplicador  = 1.0;   // Lote MULTIPLICADO a cada nível (1.0 = não multiplica)
input int    AcimaEspacamento        = 200;   // Espaçamento do 1º nível (pontos)
input int    AcimaEspacIncremento    = 50;    // Pontos SOMADOS ao espaçamento a cada nível
input double AcimaEspacMultiplicador = 1.0;   // Espaçamento MULTIPLICADO a cada nível (1.0 = fixo)
input int    AcimaTP                 = 200;   // TP por ordem (pontos, 0 = sem TP)
input int    AcimaSL                 = 0;     // SL por ordem (pontos, 0 = sem SL)

input group "====== GRID ABAIXO DO PRECO ======"
input int    AbaixoMaxOrdens          = 5;     // Qtd. máxima de níveis abaixo (0-99)
input double AbaixoLoteInicial        = 0.01;  // Lote do 1º nível
input double AbaixoLoteIncremento     = 0.01;  // Lote SOMADO a cada nível
input double AbaixoLoteMultiplicador  = 1.0;   // Lote MULTIPLICADO a cada nível (1.0 = não multiplica)
input int    AbaixoEspacamento        = 200;   // Espaçamento do 1º nível (pontos)
input int    AbaixoEspacIncremento    = 50;    // Pontos SOMADOS ao espaçamento a cada nível
input double AbaixoEspacMultiplicador = 1.0;   // Espaçamento MULTIPLICADO a cada nível (1.0 = fixo)
input int    AbaixoTP                 = 200;   // TP por ordem (pontos, 0 = sem TP)
input int    AbaixoSL                 = 0;     // SL por ordem (pontos, 0 = sem SL)

input group "====== ESTRUTURA DO GRID ======"
input ENUM_MODO_GRID      ModoGrid                = GRID_ALTERNADO; // Modo dos níveis
input ENUM_PRIMEIRA_ORDEM PrimeiraOrdem           = PRIMEIRA_VENDA; // Direção do nível 1 (modo alternado)
input bool                RearmarNiveis           = true;           // Repor a pendente de um nível que fechou no TP
input bool                ReiniciarAposFecharTudo = true;           // Montar grid novo depois de zerar tudo

input group "====== ACOMPANHAMENTO DO PRECO ======"
input bool   AcompanharPreco       = true;  // Grid acompanha o preço (âncoras só andam EM DIREÇÃO ao preço)
input int    PassoAcompanhamento   = 50;    // Só move as pendentes quando o preço andou >= X pontos

input group "====== COBERTURA DO LADO PERDEDOR ======"
input bool   CobrirLadoPerdedor    = true;  // Manter ordem stop contra o lado exposto, com lote maior
input double CoberturaMultiplicador= 1.0;   // Lote cobertura = lotesPerdedor x Mult + Inc - lotesDoOutroLado
input double CoberturaIncremento   = 0.01;  // (precisa Mult > 1 ou Inc > 0 para o lote ser MAIOR)
input int    CoberturaMaxOrdens    = 10;    // Máx. de coberturas em sequência (1-98)
input bool   GridDuranteCobertura  = true;  // false = apaga pendentes do grid enquanto houver posição aberta

input group "====== CESTA ======"
input double TP_Cesta        = 50.0;  // TP da cesta (moeda da conta, 0 = desligado)
input double SL_Cesta        = 0.0;   // SL da cesta (moeda da conta, 0 = desligado)
input bool   CestaIncluiSwap = true;  // Somar swap no P/L da cesta

input group "====== GERAL ======"
input long   MagicBase            = 770000; // Magic base (usa de MagicBase até MagicBase+799)
input int    Desvio               = 30;     // Desvio máximo (pontos)
input bool   PermitirContaNetting = false;  // Rodar mesmo em conta NETTING (não recomendado)
input string Comentario           = "GRIDP";// Comentário das ordens

//+------------------------------------------------------------------+
//| Constantes e estruturas                                          |
//+------------------------------------------------------------------+
#define SIDE_ACIMA   0
#define SIDE_ABAIXO  1
#define DIR_BUY      0
#define DIR_SELL     1
#define MAX_NIVEIS   99     // níveis do grid: n = 1..99
#define COVER_BASE   100    // coberturas: n = 100+k, k = 1..98
#define MAX_COVER    98
#define SLOTS        200

struct GridCfg
  {
   int    max;
   double lote0;
   double loteInc;
   double loteMult;
   int    esp0;
   int    espInc;
   double espMult;
   int    tp;
   int    sl;
  };

struct PendInfo
  {
   ulong  ticket;
   double price;
   double vol;
  };

//+------------------------------------------------------------------+
//| Globais                                                          |
//+------------------------------------------------------------------+
CTrade   trade;
GridCfg  g_cfg[2];
double   g_anchor[2];                 // âncora por lado
bool     g_parado   = false;
bool     g_jaMontou = false;
string   g_gvName[2];
int      g_digits;
double   g_point;
double   g_tick;
double   g_volStep;

// estado lido do servidor a cada tick
PendInfo g_pend[2][2][SLOTS];         // pendentes do grid por [lado][dir][n]
int      g_pos [2][2][SLOTS];         // posições do grid por slot
int      g_nPos  = 0;
int      g_nPend = 0;
double   g_lucro = 0.0;
double   g_lotsDir[2];                // lotes abertos por direção (grid + cobertura)
double   g_plDir[2];                  // P/L flutuante por direção
int      g_coverMaxN = 0;             // maior n (>=100) entre posições/pendentes de cobertura
int      g_nCoverPend = 0;
ulong    g_coverTicket = 0;
int      g_coverDir = -1;
int      g_coverN = 0;
double   g_coverPrice = 0.0;
double   g_coverVol = 0.0;
int      g_nCoverPos = 0;

//+------------------------------------------------------------------+
//| Magic: codifica lado/direção/nível                               |
//+------------------------------------------------------------------+
long MagicDe(const int side,const int dir,const int n)
  {
   return MagicBase + side*400 + dir*200 + n;
  }

bool DecodeMagic(const long magic,int &side,int &dir,int &n)
  {
   long off = magic - MagicBase;
   if(off < 1 || off >= 800) return false;
   side = (int)(off / 400);
   dir  = (int)((off % 400) / 200);
   n    = (int)(off % 200);
   if(n < 1 || n >= SLOTS) return false;
   return true;
  }

//+------------------------------------------------------------------+
//| Normalizações                                                    |
//+------------------------------------------------------------------+
double NormalizarLote(double lote)
  {
   double vmin = SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   double step = g_volStep;
   if(step <= 0) step = vmin;
   lote = MathFloor(lote/step + 1e-9)*step;
   if(lote < vmin) lote = vmin;
   if(lote > vmax) lote = vmax;
   int dig = (int)MathRound(-MathLog10(step));
   if(dig < 0) dig = 0;
   return NormalizeDouble(lote,dig);
  }

double NormalizarPreco(double p)
  {
   if(g_tick > 0) p = MathRound(p/g_tick)*g_tick;
   return NormalizeDouble(p,g_digits);
  }

double PrecoMedio()
  {
   double bid = SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   if(bid <= 0 || ask <= 0) return 0.0;
   return NormalizarPreco((bid+ask)/2.0);
  }

//+------------------------------------------------------------------+
//| Progressões                                                      |
//|  espaçamento_k = espaçamento_(k-1) * Mult + Inc                  |
//|  lote_k        = lote_(k-1)        * Mult + Inc                  |
//+------------------------------------------------------------------+
double EspacamentoNivel(const int side,const int k)
  {
   double esp = g_cfg[side].esp0;
   for(int i=2; i<=k; i++) esp = esp*g_cfg[side].espMult + g_cfg[side].espInc;
   return esp;
  }

double DistanciaPontos(const int side,const int n)
  {
   double total = 0.0;
   for(int k=1; k<=n; k++) total += EspacamentoNivel(side,k);
   return total;
  }

double LoteNivel(const int side,const int n)
  {
   double lote = g_cfg[side].lote0;
   for(int k=2; k<=n; k++) lote = lote*g_cfg[side].loteMult + g_cfg[side].loteInc;
   return NormalizarLote(lote);
  }

bool NivelTemDir(const int n,const int dir)
  {
   if(ModoGrid == GRID_DUPLO) return true;
   int primeira = (PrimeiraOrdem == PRIMEIRA_COMPRA) ? DIR_BUY : DIR_SELL;
   int dirNivel = ((n % 2) == 1) ? primeira : (1 - primeira);
   return (dir == dirNivel);
  }

ENUM_ORDER_TYPE TipoPendente(const int side,const int dir)
  {
   if(side == SIDE_ACIMA)  return (dir == DIR_BUY) ? ORDER_TYPE_BUY_STOP  : ORDER_TYPE_SELL_LIMIT;
   return (dir == DIR_BUY) ? ORDER_TYPE_BUY_LIMIT : ORDER_TYPE_SELL_STOP;
  }

//+------------------------------------------------------------------+
//| O preço de uma pendente desse tipo é válido agora?               |
//+------------------------------------------------------------------+
bool PrecoPendenteValido(const ENUM_ORDER_TYPE tipo,const double preco)
  {
   double ask   = SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double bid   = SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double stops = (double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*g_point;
   double frz   = (double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_FREEZE_LEVEL)*g_point;
   double d     = MathMax(stops,frz);
   switch(tipo)
     {
      case ORDER_TYPE_BUY_STOP:   return (preco >= ask + d);
      case ORDER_TYPE_SELL_LIMIT: return (preco >= bid + d);
      case ORDER_TYPE_BUY_LIMIT:  return (preco <= ask - d);
      case ORDER_TYPE_SELL_STOP:  return (preco <= bid - d);
      default: return false;
     }
  }

void CalcularSLTP(const int side,const int dir,const double preco,double &sl,double &tp)
  {
   int tpP = g_cfg[side].tp, slP = g_cfg[side].sl;
   sl = 0.0; tp = 0.0;
   if(dir == DIR_BUY)
     {
      if(tpP > 0) tp = NormalizarPreco(preco + tpP*g_point);
      if(slP > 0) sl = NormalizarPreco(preco - slP*g_point);
     }
   else
     {
      if(tpP > 0) tp = NormalizarPreco(preco - tpP*g_point);
      if(slP > 0) sl = NormalizarPreco(preco + slP*g_point);
     }
  }

//+------------------------------------------------------------------+
//| Envia uma pendente                                               |
//+------------------------------------------------------------------+
bool EnviarPendente(const int side,const int dir,const int n,const double preco,const double lote,const bool silencioso)
  {
   ENUM_ORDER_TYPE tipo = TipoPendente(side,dir);
   if(preco <= 0 || lote <= 0) return false;
   if(!PrecoPendenteValido(tipo,preco))
     {
      if(!silencioso)
         PrintFormat("Pendente %s n=%d em %s ignorada: preço atual não permite (stops/freeze level).",
                     EnumToString(tipo),n,DoubleToString(preco,g_digits));
      return false;
     }
   double sl,tp;
   CalcularSLTP(side,dir,preco,sl,tp);

   trade.SetExpertMagicNumber(MagicDe(side,dir,n));
   string cmt;
   if(n >= COVER_BASE) cmt = StringFormat("%s COB%d",Comentario,n-COVER_BASE);
   else                cmt = StringFormat("%s %s%d",Comentario,side==SIDE_ACIMA?"A":"B",n);

   bool enviado = false;
   switch(tipo)
     {
      case ORDER_TYPE_BUY_STOP:   enviado = trade.BuyStop  (lote,preco,_Symbol,sl,tp,ORDER_TIME_GTC,0,cmt); break;
      case ORDER_TYPE_SELL_LIMIT: enviado = trade.SellLimit(lote,preco,_Symbol,sl,tp,ORDER_TIME_GTC,0,cmt); break;
      case ORDER_TYPE_BUY_LIMIT:  enviado = trade.BuyLimit (lote,preco,_Symbol,sl,tp,ORDER_TIME_GTC,0,cmt); break;
      case ORDER_TYPE_SELL_STOP:  enviado = trade.SellStop (lote,preco,_Symbol,sl,tp,ORDER_TIME_GTC,0,cmt); break;
      default: break;
     }
   uint rc = trade.ResultRetcode();
   if(!enviado || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED))
     {
      PrintFormat("FALHA ao colocar %s n=%d lote %.2f em %s: retcode %u (%s)",
                  EnumToString(tipo),n,lote,DoubleToString(preco,g_digits),rc,trade.ResultRetcodeDescription());
      return false;
     }
   return true;
  }

//+------------------------------------------------------------------+
//| Move uma pendente (preço + SL/TP recalculados)                   |
//+------------------------------------------------------------------+
bool MoverPendente(const ulong ticket,const int side,const int dir,const double preco)
  {
   ENUM_ORDER_TYPE tipo = TipoPendente(side,dir);
   if(!PrecoPendenteValido(tipo,preco)) return false;
   double sl,tp;
   CalcularSLTP(side,dir,preco,sl,tp);
   if(!trade.OrderModify(ticket,preco,sl,tp,ORDER_TIME_GTC,0,0.0)) return false;
   uint rc = trade.ResultRetcode();
   return (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED);
  }

bool ApagarPendente(const ulong ticket)
  {
   if(!trade.OrderDelete(ticket))
     {
      PrintFormat("Falha ao apagar pendente %I64u: %u %s",ticket,trade.ResultRetcode(),trade.ResultRetcodeDescription());
      return false;
     }
   return true;
  }

//+------------------------------------------------------------------+
//| Lê posições e pendentes do EA                                    |
//+------------------------------------------------------------------+
void Escanear()
  {
   for(int s=0; s<2; s++)
      for(int d=0; d<2; d++)
         for(int i=0; i<SLOTS; i++)
           {
            g_pend[s][d][i].ticket = 0; g_pend[s][d][i].price = 0; g_pend[s][d][i].vol = 0;
            g_pos[s][d][i] = 0;
           }
   g_nPos = 0; g_nPend = 0; g_lucro = 0.0;
   g_lotsDir[0] = 0; g_lotsDir[1] = 0; g_plDir[0] = 0; g_plDir[1] = 0;
   g_coverMaxN = 0; g_nCoverPend = 0; g_coverTicket = 0; g_coverDir = -1; g_coverN = 0;
   g_coverPrice = 0; g_coverVol = 0; g_nCoverPos = 0;
   int s,d,n;

   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(!DecodeMagic(PositionGetInteger(POSITION_MAGIC),s,d,n)) continue;
      double vol = PositionGetDouble(POSITION_VOLUME);
      double pl  = PositionGetDouble(POSITION_PROFIT) + (CestaIncluiSwap ? PositionGetDouble(POSITION_SWAP) : 0.0);
      g_nPos++;
      g_lucro += pl;
      g_lotsDir[d] += vol;
      g_plDir[d]   += pl;
      if(n >= COVER_BASE) { g_nCoverPos++; if(n > g_coverMaxN) g_coverMaxN = n; }
      else g_pos[s][d][n]++;
     }

   for(int i=OrdersTotal()-1; i>=0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if(!DecodeMagic(OrderGetInteger(ORDER_MAGIC),s,d,n)) continue;
      g_nPend++;
      if(n >= COVER_BASE)
        {
         g_nCoverPend++;
         if(n > g_coverMaxN) g_coverMaxN = n;
         if(g_coverTicket == 0)
           {
            g_coverTicket = t; g_coverDir = d; g_coverN = n;
            g_coverPrice = OrderGetDouble(ORDER_PRICE_OPEN);
            g_coverVol   = OrderGetDouble(ORDER_VOLUME_CURRENT);
           }
         else ApagarPendente(t); // só pode existir UMA cobertura pendente
        }
      else
        {
         g_pend[s][d][n].ticket = t;
         g_pend[s][d][n].price  = OrderGetDouble(ORDER_PRICE_OPEN);
         g_pend[s][d][n].vol    = OrderGetDouble(ORDER_VOLUME_CURRENT);
        }
     }
  }

//+------------------------------------------------------------------+
//| Fecha todas as posições e apaga todas as pendentes do EA         |
//+------------------------------------------------------------------+
bool FecharTudo()
  {
   int s,d,n;
   for(int tent=0; tent<5; tent++)
     {
      bool restou = false;
      for(int i=PositionsTotal()-1; i>=0; i--)
        {
         ulong t = PositionGetTicket(i);
         if(t == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
         if(!DecodeMagic(PositionGetInteger(POSITION_MAGIC),s,d,n)) continue;
         if(!trade.PositionClose(t,(ulong)Desvio))
           {
            restou = true;
            PrintFormat("Falha ao fechar posição %I64u: %u %s",t,trade.ResultRetcode(),trade.ResultRetcodeDescription());
           }
        }
      for(int i=OrdersTotal()-1; i>=0; i--)
        {
         ulong t = OrderGetTicket(i);
         if(t == 0) continue;
         if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
         if(!DecodeMagic(OrderGetInteger(ORDER_MAGIC),s,d,n)) continue;
         if(!ApagarPendente(t)) restou = true;
        }
      if(!restou) return true;
      Sleep(300);
     }
   Print("ATENÇÃO: não foi possível fechar/apagar tudo após 5 tentativas.");
   return false;
  }

void ApagarPendentesDoGrid()
  {
   for(int s=0; s<2; s++)
      for(int d=0; d<2; d++)
         for(int n=1; n<=MAX_NIVEIS; n++)
            if(g_pend[s][d][n].ticket != 0)
               ApagarPendente(g_pend[s][d][n].ticket);
  }

//+------------------------------------------------------------------+
//| Âncoras                                                          |
//+------------------------------------------------------------------+
void SalvarAncoras()
  {
   GlobalVariableSet(g_gvName[SIDE_ACIMA], g_anchor[SIDE_ACIMA]);
   GlobalVariableSet(g_gvName[SIDE_ABAIXO],g_anchor[SIDE_ABAIXO]);
  }

// Ratchet: âncora de cima só desce, âncora de baixo só sobe (sempre em direção ao preço)
void AtualizarAncoras()
  {
   if(!AcompanharPreco) return;
   double mid = PrecoMedio();
   if(mid <= 0) return;
   double passo = PassoAcompanhamento*g_point;
   bool mudou = false;
   if(g_anchor[SIDE_ACIMA] <= 0 || mid <= g_anchor[SIDE_ACIMA] - passo)  { g_anchor[SIDE_ACIMA]  = mid; mudou = true; }
   if(g_anchor[SIDE_ABAIXO] <= 0 || mid >= g_anchor[SIDE_ABAIXO] + passo) { g_anchor[SIDE_ABAIXO] = mid; mudou = true; }
   if(mudou) SalvarAncoras();
  }

//+------------------------------------------------------------------+
//| Monta o grid completo em volta do preço atual                    |
//+------------------------------------------------------------------+
void MontarGrid()
  {
   double mid = PrecoMedio();
   if(mid <= 0) return;
   g_anchor[SIDE_ACIMA] = mid;
   g_anchor[SIDE_ABAIXO] = mid;
   SalvarAncoras();
   g_jaMontou = true;

   int colocadas = 0;
   for(int side=0; side<2; side++)
      for(int n=1; n<=g_cfg[side].max; n++)
         for(int dir=0; dir<2; dir++)
            if(NivelTemDir(n,dir))
              {
               double dist  = DistanciaPontos(side,n)*g_point;
               double preco = NormalizarPreco(side==SIDE_ACIMA ? mid+dist : mid-dist);
               if(EnviarPendente(side,dir,n,preco,LoteNivel(side,n),false)) colocadas++;
              }
   PrintFormat("Grid montado. Âncora %s. %d pendentes colocadas.",DoubleToString(mid,g_digits),colocadas);
  }

//+------------------------------------------------------------------+
//| Mantém as pendentes do grid: posição, lote, reposição            |
//+------------------------------------------------------------------+
void SincronizarGrid()
  {
   if(!GridDuranteCobertura && g_nPos > 0)
     {
      ApagarPendentesDoGrid();
      return;
     }
   for(int side=0; side<2; side++)
     {
      if(g_anchor[side] <= 0) continue;
      for(int n=1; n<=g_cfg[side].max; n++)
         for(int dir=0; dir<2; dir++)
           {
            if(!NivelTemDir(n,dir)) continue;
            if(g_pos[side][dir][n] > 0) continue;        // slot ocupado por posição

            double dist  = DistanciaPontos(side,n)*g_point;
            double preco = NormalizarPreco(side==SIDE_ACIMA ? g_anchor[side]+dist : g_anchor[side]-dist);
            double lote  = LoteNivel(side,n);

            if(g_pend[side][dir][n].ticket != 0)
              {
               // lote diferente (ex.: input mudou) -> volume não pode ser modificado, recoloca
               if(MathAbs(g_pend[side][dir][n].vol - lote) > g_volStep/2.0)
                 {
                  if(ApagarPendente(g_pend[side][dir][n].ticket))
                     EnviarPendente(side,dir,n,preco,lote,true);
                 }
               else if(MathAbs(g_pend[side][dir][n].price - preco) >= g_tick/2.0)
                  MoverPendente(g_pend[side][dir][n].ticket,side,dir,preco);
              }
            else if(RearmarNiveis)
               EnviarPendente(side,dir,n,preco,lote,true);
           }
     }
  }

//+------------------------------------------------------------------+
//| Cobertura do lado exposto                                        |
//|  lado perdedor = direção com MAIS lotes abertos (é o que perde   |
//|  se o preço andar contra). Empate: direção com menor P/L.        |
//|  cobertura = stop na direção oposta, além do preço atual,        |
//|  lote = lotesPerdedor*Mult + Inc - lotesDaCobertura.             |
//+------------------------------------------------------------------+
void SincronizarCobertura()
  {
   if(!CobrirLadoPerdedor || g_nPos == 0)
     {
      if(g_coverTicket != 0) ApagarPendente(g_coverTicket);
      return;
     }

   int perdedor;
   if(g_lotsDir[DIR_BUY] > g_lotsDir[DIR_SELL] + g_volStep/2.0)      perdedor = DIR_BUY;
   else if(g_lotsDir[DIR_SELL] > g_lotsDir[DIR_BUY] + g_volStep/2.0) perdedor = DIR_SELL;
   else perdedor = (g_plDir[DIR_BUY] <= g_plDir[DIR_SELL]) ? DIR_BUY : DIR_SELL;

   int cobDir  = 1 - perdedor;
   int cobSide = (cobDir == DIR_BUY) ? SIDE_ACIMA : SIDE_ABAIXO;   // buy stop acima / sell stop abaixo

   int k = (g_coverMaxN >= COVER_BASE) ? (g_coverMaxN - COVER_BASE + 1) : 1;
   // se a pendente de cobertura atual é a própria "k", não conta como passo novo
   if(g_coverTicket != 0 && g_coverN == g_coverMaxN) k = g_coverN - COVER_BASE;
   if(k < 1) k = 1;
   if(k > CoberturaMaxOrdens)
     {
      if(g_coverTicket != 0) ApagarPendente(g_coverTicket);
      return;
     }

   double lote = NormalizarLote(g_lotsDir[perdedor]*CoberturaMultiplicador + CoberturaIncremento - g_lotsDir[cobDir]);

   double precoAnterior = 0.0;
   if(g_coverTicket != 0)
     {
      bool mesma = (g_coverDir == cobDir && g_coverN == COVER_BASE + k && MathAbs(g_coverVol - lote) <= g_volStep/2.0);
      if(mesma) return;                                  // já está certa
      if(g_coverDir == cobDir) precoAnterior = g_coverPrice;  // só o lote mudou: mantém o preço
      if(!ApagarPendente(g_coverTicket)) return;
     }

   double mid = PrecoMedio();
   if(mid <= 0) return;
   double dist  = EspacamentoNivel(cobSide,k)*g_point;
   double preco = (cobDir == DIR_BUY) ? mid + dist : mid - dist;
   if(precoAnterior > 0 && PrecoPendenteValido(TipoPendente(cobSide,cobDir),precoAnterior))
      preco = precoAnterior;
   preco = NormalizarPreco(preco);

   if(EnviarPendente(cobSide,cobDir,COVER_BASE+k,preco,lote,false))
      PrintFormat("Cobertura %d: %s lote %.2f em %s (lado exposto: %s %.2f lotes)",
                  k,cobDir==DIR_BUY?"BUY STOP":"SELL STOP",lote,DoubleToString(preco,g_digits),
                  perdedor==DIR_BUY?"COMPRA":"VENDA",g_lotsDir[perdedor]);
  }

//+------------------------------------------------------------------+
//| Painel no gráfico                                                |
//+------------------------------------------------------------------+
void Painel()
  {
   string s = "GridProgressivoDuplo v2";
   s += "\nÂncora acima: " + (g_anchor[SIDE_ACIMA]>0 ? DoubleToString(g_anchor[SIDE_ACIMA],g_digits) : "-");
   s += " | Âncora abaixo: " + (g_anchor[SIDE_ABAIXO]>0 ? DoubleToString(g_anchor[SIDE_ABAIXO],g_digits) : "-");
   s += StringFormat("\nPosições: %d (compra %.2f / venda %.2f lotes) | Pendentes: %d",
                     g_nPos,g_lotsDir[DIR_BUY],g_lotsDir[DIR_SELL],g_nPend);
   if(g_coverTicket != 0)
      s += StringFormat("\nCobertura %d: %s %.2f @ %s",g_coverN-COVER_BASE,
                        g_coverDir==DIR_BUY?"BUY STOP":"SELL STOP",g_coverVol,DoubleToString(g_coverPrice,g_digits));
   else
      s += "\nCobertura: nenhuma";
   s += StringFormat("\nP/L cesta: %.2f | TP cesta: %s | SL cesta: %s",
                     g_lucro,
                     TP_Cesta>0 ? DoubleToString(TP_Cesta,2) : "off",
                     SL_Cesta>0 ? DoubleToString(SL_Cesta,2) : "off");
   if(g_parado) s += "\nEA PARADO (ReiniciarAposFecharTudo = false)";
   Comment(s);
  }

//+------------------------------------------------------------------+
//| Plano no log                                                     |
//+------------------------------------------------------------------+
void ImprimirPlano()
  {
   for(int side=0; side<2; side++)
     {
      double somaLote = 0.0;
      string lado = (side==SIDE_ACIMA) ? "ACIMA" : "ABAIXO";
      PrintFormat("--- Plano %s (%d níveis) ---",lado,g_cfg[side].max);
      for(int n=1; n<=g_cfg[side].max; n++)
        {
         double lote = LoteNivel(side,n);
         int qtd = 0; string dirs = "";
         if(NivelTemDir(n,DIR_BUY))  { dirs += "COMPRA "; qtd++; }
         if(NivelTemDir(n,DIR_SELL)) { dirs += "VENDA ";  qtd++; }
         somaLote += lote*qtd;
         PrintFormat("  nível %d: %.0f pts da âncora | lote %.2f | %s",n,DistanciaPontos(side,n),lote,dirs);
        }
      PrintFormat("  Lote total se TODOS os níveis %s forem ativados: %.2f",lado,somaLote);
     }
   if(CobrirLadoPerdedor)
      PrintFormat("Cobertura: até %d passos, lote = perdedor x %.2f + %.2f - outro lado. Espaçamento do passo k = espaçamento do nível k do lado onde a cobertura fica.",
                  CoberturaMaxOrdens,CoberturaMultiplicador,CoberturaIncremento);
  }

//+------------------------------------------------------------------+
//| OnInit                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_digits  = (int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
   g_point   = SymbolInfoDouble(_Symbol,SYMBOL_POINT);
   g_tick    = SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   g_volStep = SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   if(g_volStep <= 0) g_volStep = SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   g_gvName[SIDE_ACIMA]  = "GRIDP_" + _Symbol + "_" + IntegerToString(MagicBase) + "_A";
   g_gvName[SIDE_ABAIXO] = "GRIDP_" + _Symbol + "_" + IntegerToString(MagicBase) + "_B";
   g_anchor[0] = 0; g_anchor[1] = 0;

   ENUM_ACCOUNT_MARGIN_MODE mm = (ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE);
   if(mm != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING && !PermitirContaNetting)
     {
      Alert("Conta NETTING: compra e venda no mesmo ativo se anulam, o grid alternado e a cobertura não funcionam como desenhados. ",
            "Use conta HEDGING ou marque PermitirContaNetting=true por sua conta e risco.");
      return INIT_PARAMETERS_INCORRECT;
     }

   g_cfg[SIDE_ACIMA].max      = AcimaMaxOrdens;
   g_cfg[SIDE_ACIMA].lote0    = AcimaLoteInicial;
   g_cfg[SIDE_ACIMA].loteInc  = AcimaLoteIncremento;
   g_cfg[SIDE_ACIMA].loteMult = AcimaLoteMultiplicador;
   g_cfg[SIDE_ACIMA].esp0     = AcimaEspacamento;
   g_cfg[SIDE_ACIMA].espInc   = AcimaEspacIncremento;
   g_cfg[SIDE_ACIMA].espMult  = AcimaEspacMultiplicador;
   g_cfg[SIDE_ACIMA].tp       = AcimaTP;
   g_cfg[SIDE_ACIMA].sl       = AcimaSL;

   g_cfg[SIDE_ABAIXO].max      = AbaixoMaxOrdens;
   g_cfg[SIDE_ABAIXO].lote0    = AbaixoLoteInicial;
   g_cfg[SIDE_ABAIXO].loteInc  = AbaixoLoteIncremento;
   g_cfg[SIDE_ABAIXO].loteMult = AbaixoLoteMultiplicador;
   g_cfg[SIDE_ABAIXO].esp0     = AbaixoEspacamento;
   g_cfg[SIDE_ABAIXO].espInc   = AbaixoEspacIncremento;
   g_cfg[SIDE_ABAIXO].espMult  = AbaixoEspacMultiplicador;
   g_cfg[SIDE_ABAIXO].tp       = AbaixoTP;
   g_cfg[SIDE_ABAIXO].sl       = AbaixoSL;

   for(int side=0; side<2; side++)
     {
      string lado = (side==SIDE_ACIMA) ? "Acima" : "Abaixo";
      if(g_cfg[side].max < 0 || g_cfg[side].max > MAX_NIVEIS)
        { Alert(lado,"MaxOrdens deve estar entre 0 e ",MAX_NIVEIS); return INIT_PARAMETERS_INCORRECT; }
      if(g_cfg[side].esp0 <= 0)
        { Alert(lado,"Espacamento deve ser > 0 (também é usado pela cobertura)"); return INIT_PARAMETERS_INCORRECT; }
      if(g_cfg[side].lote0 <= 0 || g_cfg[side].loteMult <= 0 || g_cfg[side].loteInc < 0)
        { Alert(lado,": lote inicial/multiplicador devem ser > 0 e incremento >= 0"); return INIT_PARAMETERS_INCORRECT; }
      if(g_cfg[side].espMult <= 0 || g_cfg[side].espInc < 0)
        { Alert(lado,": multiplicador de espaçamento deve ser > 0 e incremento >= 0"); return INIT_PARAMETERS_INCORRECT; }
      if(g_cfg[side].tp < 0 || g_cfg[side].sl < 0)
        { Alert(lado,": TP/SL não podem ser negativos"); return INIT_PARAMETERS_INCORRECT; }
     }
   if(g_cfg[SIDE_ACIMA].max + g_cfg[SIDE_ABAIXO].max == 0)
     { Alert("Os dois grids estão com 0 níveis. Nada a fazer."); return INIT_PARAMETERS_INCORRECT; }
   if(TP_Cesta < 0 || SL_Cesta < 0)
     { Alert("TP_Cesta e SL_Cesta não podem ser negativos."); return INIT_PARAMETERS_INCORRECT; }
   if(PassoAcompanhamento < 1)
     { Alert("PassoAcompanhamento deve ser >= 1 ponto."); return INIT_PARAMETERS_INCORRECT; }
   if(CobrirLadoPerdedor)
     {
      if(CoberturaMaxOrdens < 1 || CoberturaMaxOrdens > MAX_COVER)
        { Alert("CoberturaMaxOrdens deve estar entre 1 e ",MAX_COVER); return INIT_PARAMETERS_INCORRECT; }
      if(CoberturaMultiplicador < 1.0 || CoberturaIncremento < 0 || (CoberturaMultiplicador == 1.0 && CoberturaIncremento <= 0))
        { Alert("Cobertura: Multiplicador >= 1 e, para o lote ser MAIOR que o lado perdedor, Multiplicador > 1 ou Incremento > 0."); return INIT_PARAMETERS_INCORRECT; }
     }

   long stops = SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL);
   long spreadPts = SymbolInfoInteger(_Symbol,SYMBOL_SPREAD);
   for(int side=0; side<2; side++)
      if(g_cfg[side].esp0 <= stops + spreadPts/2)
         PrintFormat("AVISO: espaçamento do 1º nível %s (%d pts) <= stops level + meio spread (%d pts). O nível 1 pode ser rejeitado.",
                     side==SIDE_ACIMA?"ACIMA":"ABAIXO",g_cfg[side].esp0,(int)(stops+spreadPts/2));
   if(TP_Cesta <= 0 && SL_Cesta <= 0)
      Print("AVISO: cesta desligada (TP_Cesta e SL_Cesta = 0). Só os TPs individuais fecham posições.");
   if(SL_Cesta <= 0 && AcimaSL == 0 && AbaixoSL == 0)
      Print("AVISO: NENHUM stop de perda configurado (nem por ordem, nem por cesta). Perda potencial ilimitada.");

   trade.SetDeviationInPoints(Desvio);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetAsyncMode(false);
   trade.LogLevel(LOG_LEVEL_ERRORS);

   for(int side=0; side<2; side++)
      if(GlobalVariableCheck(g_gvName[side]))
         g_anchor[side] = GlobalVariableGet(g_gvName[side]);

   ImprimirPlano();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   Comment("");
  }

//+------------------------------------------------------------------+
//| OnTick                                                           |
//+------------------------------------------------------------------+
void OnTick()
  {
   if(g_parado) { Painel(); return; }

   Escanear();

   //--- cesta
   if(g_nPos > 0)
     {
      bool fechar = false; string motivo = "";
      if(TP_Cesta > 0 && g_lucro >= TP_Cesta)  { fechar = true; motivo = "TP da cesta"; }
      if(SL_Cesta > 0 && g_lucro <= -SL_Cesta) { fechar = true; motivo = "SL da cesta"; }
      if(fechar)
        {
         PrintFormat("%s atingido (P/L %.2f). Fechando posições e apagando pendentes.",motivo,g_lucro);
         FecharTudo();
         if(!ReiniciarAposFecharTudo) { g_parado = true; Print("ReiniciarAposFecharTudo = false: EA parado."); }
         Escanear();
         Painel();
         return;
        }
     }

   //--- nada no servidor: montar (ou parar)
   if(g_nPos == 0 && g_nPend == 0)
     {
      if(g_jaMontou && !ReiniciarAposFecharTudo)
        {
         g_parado = true;
         Print("Tudo zerado e ReiniciarAposFecharTudo = false: EA parado.");
        }
      else
         MontarGrid();
      Painel();
      return;
     }

   //--- grid acompanha o preço + reposição + cobertura
   AtualizarAncoras();
   SincronizarGrid();
   SincronizarCobertura();
   Painel();
  }
//+------------------------------------------------------------------+
