//+------------------------------------------------------------------+
//|                               XAUUSD-Hybrid-EA-Fixed.mq5           |
//|                   Hybrid EA: ML + Indicator Confirmation             |
//|              Fixed: Proper SYMBOL usage, PositionSelect, and logic    |
//+------------------------------------------------------------------+
#property copyright "2025"
#property version   "2.00"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

//--- Inputs
input string   SYMBOL       = "XAUUSD";
input double   RiskPct      = 0.015;
input double   AccountBal   = 100;
input double   MinScore     = 65.0;
input ulong    MagicNumber  = 12345;
input bool     EnableLogging = true;

//--- Indicator handle
int handleIndicator = -1;

//--- Global signal storage
string ml_signal = "";
datetime last_bar_time = 0;

//+------------------------------------------------------------------+
//| Read ML Signal from common folder                                  |
//+------------------------------------------------------------------+
string ReadMLSignal(string filename="signal.txt")
{
   string path = TerminalInfoString(TERMINAL_COMMONDATA_PATH) + "\\Files\\" + filename;
   int handle = FileOpen(path, FILE_READ|FILE_TXT|FILE_COMMON);
   if(handle == INVALID_HANDLE)
   {
      // Try current directory
      handle = FileOpen(filename, FILE_READ|FILE_TXT);
      if(handle == INVALID_HANDLE) return "";
   }
   string signal = FileReadString(handle);
   FileClose(handle);
   StringTrimLeft(signal);
   StringTrimRight(signal);
   return signal;
}

//+------------------------------------------------------------------+
//| Expert initialization function                                     |
//+------------------------------------------------------------------+
int OnInit()
{
   // Validate and select symbol
   if(!SymbolSelect(SYMBOL, true))
   {
      Print("ERROR: Cannot select symbol ", SYMBOL);
      return INIT_FAILED;
   }
   
   // Create indicator handle
   handleIndicator = iCustom(SYMBOL, _Period, "XAUUSD_Signal_Indicator");
   if(handleIndicator < 0)
   {
      Print("ERROR: Failed to load indicator. Error: ", GetLastError());
      Print("Will use standalone mode without indicator.");
   }
   
   if(EnableLogging)
      Print("Hybrid EA initialized. Waiting for ML signal...");
   
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Check if position exists                                           |
//+------------------------------------------------------------------+
bool HasPosition()
{
   for(int i = 0; i < PositionsTotal(); i++)
   {
      if(PositionGetSymbol(i) == SYMBOL && PositionGetInteger(POSITION_MAGIC) == MagicNumber)
         return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Check for new bar                                                |
//+------------------------------------------------------------------+
bool IsNewBar()
{
   MqlRates rates[];
   if(CopyRates(SYMBOL, _Period, 0, 1, rates) <= 0)
      return false;
   
   datetime current_bar_time = rates[0].time;
   if(current_bar_time != last_bar_time)
   {
      last_bar_time = current_bar_time;
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Expert tick function                                               |
//+------------------------------------------------------------------+
void OnTick()
{
   // Only process on new candle
   if(!IsNewBar()) return;
   
   // Read ML signal
   string mlSignal = ReadMLSignal();
   if(mlSignal != "LONG" && mlSignal != "SHORT" && mlSignal != "Buy" && mlSignal != "Sell") 
      return;
   
   // Get indicator values
   double buyArr[1], sellArr[1];
   bool indicatorBuy = false, indicatorSell = false;
   
   if(handleIndicator > 0)
   {
      if(CopyBuffer(handleIndicator, 0, 0, 1, buyArr) == 1 && buyArr[0] != EMPTY_VALUE)
         indicatorBuy = true;
      if(CopyBuffer(handleIndicator, 1, 0, 1, sellArr) == 1 && sellArr[0] != EMPTY_VALUE)
         indicatorSell = true;
   }
   
   // Normalize signal to LONG/SHORT
   string side = mlSignal;
   if(mlSignal == "Buy") side = "LONG";
   if(mlSignal == "Sell") side = "SHORT";
   
   // Check for agreement (or use ML signal if no indicator)
   bool agreed = true;
   if(handleIndicator > 0)
   {
      if(side == "LONG" && !indicatorBuy) agreed = false;
      if(side == "SHORT" && !indicatorSell) agreed = false;
   }
   
   if(!agreed) return;
   
   if(EnableLogging)
      Print("ML Signal Confirmed: ", side);
   
   // Check for existing position
   if(HasPosition()) 
   {
      if(EnableLogging)
         Print("Position already exists");
      return;
   }
   
   // Calculate entry, SL, TP
   double entry = side == "LONG" ? SymbolInfoDouble(SYMBOL, SYMBOL_ASK) 
                                 : SymbolInfoDouble(SYMBOL, SYMBOL_BID);
   
   double sl = side == "LONG" ? entry * 0.985 : entry * 1.015;
   double tp = side == "LONG" ? entry * 1.015 : entry * 0.985;
   
   // Calculate lot size
   double sl_diff = MathAbs(entry - sl);
   if(sl_diff <= 0) return;
   
   double lotSize = NormalizeDouble(AccountBal * RiskPct / sl_diff, 2);
   lotSize = MathMax(lotSize, SymbolInfoDouble(SYMBOL, SYMBOL_VOLUME_MIN));
   
   // Place order
   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action = TRADE_ACTION_DEAL;
   req.symbol = SYMBOL;
   req.volume = lotSize;
   req.type = (side == "LONG") ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   req.price = entry;
   req.sl = NormalizeDouble(sl, _Digits);
   req.tp = NormalizeDouble(tp, _Digits);
   req.deviation = 20;
   req.magic = MagicNumber;
   
   if(!OrderSend(req, res))
      Print("OrderSend failed: ", GetLastError());
   else
      Print("Order placed: ", side, " ", lotSize, " lots at ", entry);
}
//+------------------------------------------------------------------+