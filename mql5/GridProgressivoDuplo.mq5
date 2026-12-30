//+------------------------------------------------------------------+
//|                                          GridProgressivoDuplo.mq5 |
//|                                                                  |
//|  Grid bidirecional ACIMA e ABAIXO do preço.                      |
//|  - Em cada grid os níveis alternam venda/compra (ou têm os dois).|
//|  - Lote e espaçamento crescem nível a nível (progressivos).      |
//|  - TP (e SL opcional) por ordem, gravados na própria ordem.      |
//|  - TP (e SL opcional) por CESTA: fecha tudo quando o P/L somado  |
//|    das posições abertas atinge o valor.                          |
//|                                                                  |
//|  Requer conta HEDGING (compras e vendas coexistem no mesmo ativo)|
//+------------------------------------------------------------------+
#property copyright   "Uso próprio"
#property version     "1.00"
#property description "Grid acima e abaixo do preço, níveis alternados compra/venda,"
#property description "lote e espaçamento progressivos, TP por ordem e TP/SL por cesta."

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
input int    AcimaMaxOrdens          = 5;     // Qtd. máxima de níveis acima
input double AcimaLoteInicial        = 0.01;  // Lote do 1º nível
input double AcimaLoteIncremento     = 0.01;  // Lote SOMADO a cada nível
input double AcimaLoteMultiplicador  = 1.0;   // Lote MULTIPLICADO a cada nível (1.0 = não multiplica)
input int    AcimaEspacamento        = 200;   // Espaçamento do 1º nível (pontos)
input int    AcimaEspacIncremento    = 50;    // Pontos SOMADOS ao espaçamento a cada nível
input double AcimaEspacMultiplicador = 1.0;   // Espaçamento MULTIPLICADO a cada nível (1.0 = fixo)
input int    AcimaTP                 = 200;   // TP por ordem (pontos, 0 = sem TP)
input int    AcimaSL                 = 0;     // SL por ordem (pontos, 0 = sem SL)

input group "====== GRID ABAIXO DO PRECO ======"
input int    AbaixoMaxOrdens          = 5;     // Qtd. máxima de níveis abaixo
input double AbaixoLoteInicial        = 0.01;  // Lote do 1º nível
input double AbaixoLoteIncremento     = 0.01;  // Lote SOMADO a cada nível
input double AbaixoLoteMultiplicador  = 1.0;   // Lote MULTIPLICADO a cada nível (1.0 = não multiplica)
input int    AbaixoEspacamento        = 200;   // Espaçamento do 1º nível (pontos)
input int    AbaixoEspacIncremento    = 50;    // Pontos SOMADOS ao espaçamento a cada nível
input double AbaixoEspacMultiplicador = 1.0;   // Espaçamento MULTIPLICADO a cada nível (1.0 = fixo)
input int    AbaixoTP                 = 200;   // TP por ordem (pontos, 0 = sem TP)
input int    AbaixoSL                 = 0;     // SL por ordem (pontos, 0 = sem SL)

input group "====== ESTRUTURA DO GRID ======"
input ENUM_MODO_GRID      ModoGrid              = GRID_ALTERNADO; // Modo dos níveis
input ENUM_PRIMEIRA_ORDEM PrimeiraOrdem         = PRIMEIRA_VENDA; // Direção do nível 1 (modo alternado)
input bool                RearmarNiveis         = false;          // Repor a ordem de um nível que fechou no TP
input bool                ReiniciarAposFecharTudo = true;         // Montar grid novo depois de zerar tudo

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
#define SIDE_ACIMA  0
#define SIDE_ABAIXO 1
#define DIR_BUY     0
#define DIR_SELL    1
#define MAX_NIVEIS  199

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

//+------------------------------------------------------------------+
//| Globais                                                          |
//+------------------------------------------------------------------+
CTrade   trade;
GridCfg  g_cfg[2];
double   g_anchor   = 0.0;     // preço de referência do grid atual
bool     g_parado   = false;   // EA parou (não reinicia)
bool     g_jaMontou = false;   // já montou um grid nesta execução
string   g_gvName;             // variável global do terminal com a âncora
int      g_digits;
double   g_point;
double   g_tick;

// mapa do que existe no servidor: [lado][direção][nível]
int      g_pend[2][2][MAX_NIVEIS+1];
int      g_pos [2][2][MAX_NIVEIS+1];
int      g_nPos  = 0;
int      g_nPend = 0;
double   g_lucro = 0.0;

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
   if(n < 1 || n > MAX_NIVEIS) return false;
   return true;
  }

//+------------------------------------------------------------------+
//| Normalizações                                                    |
//+------------------------------------------------------------------+
double NormalizarLote(double lote)
  {
   double vmin = SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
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

//+------------------------------------------------------------------+
//| Progressões                                                      |
//|  espaçamento_k = espaçamento_(k-1) * Mult + Inc                  |
//|  lote_k        = lote_(k-1)        * Mult + Inc                  |
//+------------------------------------------------------------------+
double DistanciaPontos(const int side,const int n)
  {
   double total = 0.0;
   double esp   = g_cfg[side].esp0;
   for(int k=1; k<=n; k++)
     {
      if(k > 1) esp = esp*g_cfg[side].espMult + g_cfg[side].espInc;
      total += esp;
     }
   return total;
  }

double LoteNivel(const int side,const int n)
  {
   double lote = g_cfg[side].lote0;
   for(int k=2; k<=n; k++)
      lote = lote*g_cfg[side].loteMult + g_cfg[side].loteInc;
   return NormalizarLote(lote);
  }

//+------------------------------------------------------------------+
//| O nível n tem ordem na direção dir?                              |
//+------------------------------------------------------------------+
bool NivelTemDir(const int n,const int dir)
  {
   if(ModoGrid == GRID_DUPLO) return true;
   int primeira = (PrimeiraOrdem == PRIMEIRA_COMPRA) ? DIR_BUY : DIR_SELL;
   int dirNivel = ((n % 2) == 1) ? primeira : (1 - primeira);
   return (dir == dirNivel);
  }

//+------------------------------------------------------------------+
//| Coloca a ordem pendente de um nível                              |
//+------------------------------------------------------------------+
bool ColocarOrdem(const int side,const int dir,const int n,const bool silencioso)
  {
   double dist  = DistanciaPontos(side,n)*g_point;
   double preco = (side == SIDE_ACIMA) ? g_anchor + dist : g_anchor - dist;
   preco = NormalizarPreco(preco);
   if(preco <= 0) return false;

   double lote = LoteNivel(side,n);
   int    tpP  = g_cfg[side].tp;
   int    slP  = g_cfg[side].sl;
   double tp = 0.0, sl = 0.0;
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

   double ask   = SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double bid   = SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double stops = (double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*g_point;
   double frz   = (double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_FREEZE_LEVEL)*g_point;
   double minDist = MathMax(stops,frz);

   ENUM_ORDER_TYPE tipo = ORDER_TYPE_BUY_STOP;
   bool distOk = false;
   if(side == SIDE_ACIMA && dir == DIR_BUY)   { tipo = ORDER_TYPE_BUY_STOP;   distOk = (preco >= ask + minDist); }
   if(side == SIDE_ACIMA && dir == DIR_SELL)  { tipo = ORDER_TYPE_SELL_LIMIT; distOk = (preco >= bid + minDist); }
   if(side == SIDE_ABAIXO && dir == DIR_BUY)  { tipo = ORDER_TYPE_BUY_LIMIT;  distOk = (preco <= ask - minDist); }
   if(side == SIDE_ABAIXO && dir == DIR_SELL) { tipo = ORDER_TYPE_SELL_STOP;  distOk = (preco <= bid - minDist); }

   if(!distOk)
     {
      if(!silencioso)
         PrintFormat("Nível %s%d %s em %s ignorado: preço atual não permite essa pendente (stops level %.0f pts).",
                     side==SIDE_ACIMA?"A":"B", n, dir==DIR_BUY?"COMPRA":"VENDA",
                     DoubleToString(preco,g_digits), minDist/g_point);
      return false;
     }

   trade.SetExpertMagicNumber(MagicDe(side,dir,n));
   string cmt = StringFormat("%s %s%d",Comentario,side==SIDE_ACIMA?"A":"B",n);

   bool enviado = false;
   switch(tipo)
     {
      case ORDER_TYPE_BUY_STOP:   enviado = trade.BuyStop (lote,preco,_Symbol,sl,tp,ORDER_TIME_GTC,0,cmt); break;
      case ORDER_TYPE_SELL_LIMIT: enviado = trade.SellLimit(lote,preco,_Symbol,sl,tp,ORDER_TIME_GTC,0,cmt); break;
      case ORDER_TYPE_BUY_LIMIT:  enviado = trade.BuyLimit (lote,preco,_Symbol,sl,tp,ORDER_TIME_GTC,0,cmt); break;
      case ORDER_TYPE_SELL_STOP:  enviado = trade.SellStop (lote,preco,_Symbol,sl,tp,ORDER_TIME_GTC,0,cmt); break;
      default: break;
     }

   uint rc = trade.ResultRetcode();
   if(!enviado || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED))
     {
      PrintFormat("FALHA ao colocar %s %s%d lote %.2f em %s: retcode %u (%s)",
                  EnumToString(tipo), side==SIDE_ACIMA?"A":"B", n, lote,
                  DoubleToString(preco,g_digits), rc, trade.ResultRetcodeDescription());
      return false;
     }
   return true;
  }

//+------------------------------------------------------------------+
//| Lê posições e pendentes do EA                                    |
//+------------------------------------------------------------------+
void Escanear()
  {
   ArrayInitialize(g_pend,0);
   ArrayInitialize(g_pos,0);
   g_nPos = 0; g_nPend = 0; g_lucro = 0.0;
   int s,d,n;

   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(!DecodeMagic(PositionGetInteger(POSITION_MAGIC),s,d,n)) continue;
      g_pos[s][d][n] = 1;
      g_nPos++;
      g_lucro += PositionGetDouble(POSITION_PROFIT);
      if(CestaIncluiSwap) g_lucro += PositionGetDouble(POSITION_SWAP);
     }

   for(int i=OrdersTotal()-1; i>=0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      if(!DecodeMagic(OrderGetInteger(ORDER_MAGIC),s,d,n)) continue;
      g_pend[s][d][n] = 1;
      g_nPend++;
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
         if(!trade.OrderDelete(t))
           {
            restou = true;
            PrintFormat("Falha ao apagar pendente %I64u: %u %s",t,trade.ResultRetcode(),trade.ResultRetcodeDescription());
           }
        }

      if(!restou) return true;
      Sleep(300);
     }
   Print("ATENÇÃO: não foi possível fechar/apagar tudo após 5 tentativas.");
   return false;
  }

//+------------------------------------------------------------------+
//| Monta o grid completo em volta do preço atual                    |
//+------------------------------------------------------------------+
void MontarGrid()
  {
   double bid = SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   if(bid <= 0 || ask <= 0) return;

   g_anchor = NormalizarPreco((bid+ask)/2.0);
   GlobalVariableSet(g_gvName,g_anchor);
   g_jaMontou = true;

   int colocadas = 0;
   for(int side=0; side<2; side++)
      for(int n=1; n<=g_cfg[side].max; n++)
         for(int dir=0; dir<2; dir++)
            if(NivelTemDir(n,dir))
               if(ColocarOrdem(side,dir,n,false)) colocadas++;

   PrintFormat("Grid montado. Âncora %s. %d ordens pendentes colocadas.",DoubleToString(g_anchor,g_digits),colocadas);
  }

//+------------------------------------------------------------------+
//| Repõe níveis que não têm nem pendente nem posição                |
//+------------------------------------------------------------------+
void RearmarFaltantes()
  {
   if(g_anchor <= 0) return;
   for(int side=0; side<2; side++)
      for(int n=1; n<=g_cfg[side].max; n++)
         for(int dir=0; dir<2; dir++)
            if(NivelTemDir(n,dir) && g_pos[side][dir][n]==0 && g_pend[side][dir][n]==0)
               ColocarOrdem(side,dir,n,true);
  }

//+------------------------------------------------------------------+
//| Painel no gráfico                                                |
//+------------------------------------------------------------------+
void Painel()
  {
   string s = "GridProgressivoDuplo";
   s += "\nÂncora: " + (g_anchor>0 ? DoubleToString(g_anchor,g_digits) : "-");
   s += StringFormat("\nPosições: %d | Pendentes: %d",g_nPos,g_nPend);
   s += StringFormat("\nP/L cesta: %.2f | TP cesta: %s | SL cesta: %s",
                     g_lucro,
                     TP_Cesta>0 ? DoubleToString(TP_Cesta,2) : "off",
                     SL_Cesta>0 ? DoubleToString(SL_Cesta,2) : "off");
   if(g_parado) s += "\nEA PARADO (ReiniciarAposFecharTudo = false)";
   Comment(s);
  }

//+------------------------------------------------------------------+
//| Imprime o plano de níveis no log (para conferir lotes/distâncias)|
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
         int qtd = 0;
         string dirs = "";
         if(NivelTemDir(n,DIR_BUY))  { dirs += "COMPRA "; qtd++; }
         if(NivelTemDir(n,DIR_SELL)) { dirs += "VENDA ";  qtd++; }
         somaLote += lote*qtd;
         PrintFormat("  nível %d: %.0f pts da âncora | lote %.2f | %s",n,DistanciaPontos(side,n),lote,dirs);
        }
      PrintFormat("  Lote total se TODOS os níveis %s forem ativados: %.2f",lado,somaLote);
     }
  }

//+------------------------------------------------------------------+
//| OnInit                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_digits = (int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
   g_point  = SymbolInfoDouble(_Symbol,SYMBOL_POINT);
   g_tick   = SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   g_gvName = "GRIDP_" + _Symbol + "_" + IntegerToString(MagicBase);

   //--- conta netting?
   ENUM_ACCOUNT_MARGIN_MODE mm = (ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE);
   if(mm != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING && !PermitirContaNetting)
     {
      Alert("Conta NETTING: compra e venda no mesmo ativo se anulam, o grid alternado não funciona como desenhado. ",
            "Use conta HEDGING ou marque PermitirContaNetting=true por sua conta e risco.");
      return INIT_PARAMETERS_INCORRECT;
     }

   //--- configurações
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

   //--- validação
   for(int side=0; side<2; side++)
     {
      string lado = (side==SIDE_ACIMA) ? "Acima" : "Abaixo";
      if(g_cfg[side].max < 0 || g_cfg[side].max > MAX_NIVEIS)
        { Alert(lado,"MaxOrdens deve estar entre 0 e ",MAX_NIVEIS); return INIT_PARAMETERS_INCORRECT; }
      if(g_cfg[side].max > 0 && g_cfg[side].esp0 <= 0)
        { Alert(lado,"Espacamento deve ser > 0"); return INIT_PARAMETERS_INCORRECT; }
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

   long stops = SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL);
   long spreadPts = SymbolInfoInteger(_Symbol,SYMBOL_SPREAD);
   for(int side=0; side<2; side++)
      if(g_cfg[side].max > 0 && g_cfg[side].esp0 <= stops + spreadPts/2)
         PrintFormat("AVISO: espaçamento do 1º nível %s (%d pts) é menor ou igual ao stops level + meio spread (%d pts). O nível 1 pode ser rejeitado.",
                     side==SIDE_ACIMA?"ACIMA":"ABAIXO",g_cfg[side].esp0,(int)(stops+spreadPts/2));
   if(TP_Cesta <= 0 && SL_Cesta <= 0)
      Print("AVISO: cesta desligada (TP_Cesta e SL_Cesta = 0). Só os TPs individuais fecham posições.");
   if(SL_Cesta <= 0 && AcimaSL == 0 && AbaixoSL == 0)
      Print("AVISO: NENHUM stop de perda configurado (nem por ordem, nem por cesta). Perda potencial ilimitada.");

   //--- CTrade
   trade.SetDeviationInPoints(Desvio);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetAsyncMode(false);
   trade.LogLevel(LOG_LEVEL_ERRORS);

   //--- âncora salva (sobrevive a reinício do terminal)
   if(GlobalVariableCheck(g_gvName))
      g_anchor = GlobalVariableGet(g_gvName);

   ImprimirPlano();
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
//| OnDeinit                                                         |
//+------------------------------------------------------------------+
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
      bool fechar = false;
      string motivo = "";
      if(TP_Cesta > 0 && g_lucro >= TP_Cesta)  { fechar = true; motivo = "TP da cesta"; }
      if(SL_Cesta > 0 && g_lucro <= -SL_Cesta) { fechar = true; motivo = "SL da cesta"; }
      if(fechar)
        {
         PrintFormat("%s atingido (P/L %.2f). Fechando posições e apagando pendentes.",motivo,g_lucro);
         FecharTudo();
         if(!ReiniciarAposFecharTudo)
           {
            g_parado = true;
            Print("ReiniciarAposFecharTudo = false: EA parado.");
           }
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
     }
   else if(RearmarNiveis)
      RearmarFaltantes();

   Painel();
  }
//+------------------------------------------------------------------+
