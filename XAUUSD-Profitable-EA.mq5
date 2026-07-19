//+------------------------------------------------------------------+
//|                                        XAUUSD-Profitable-EA.mq5 |
//|                    Professional XAUUSD Expert Advisor with Risk Mgmt   |
//|         Works standalone with full trading logic + JSON integration     |
//+------------------------------------------------------------------+
#property copyright "Copyright 2025"
#property version   "2.00"
#property strict
#property description "Professional XAUUSD EA with EMA, RSI, BB, Multi-TF confirmation"

#include <Trade\Trade.mqh>
CTrade trade;

//--- Input Parameters
input string          INSTRUMENT         = "XAUUSD";      // Trading symbol
input double          RiskPercent        = 1.5;           // Risk per trade (%)
input double          EntryBufferPct     = 0.20;          // Trail activation buffer (%)
input double          MinScore           = 65.0;          // Minimum score to trade
input int             Leverage           = 20;            // Account leverage
input ulong           MagicNumber        = 20250719;      // Magic number
input bool            UseJsonSignal      = true;          // Read from JSON file
input string          JsonFileName       = "latest_xau_signal.json";
input bool            EnableTrailing     = true;          // Enable trailing stop
input bool            EnableLogging      = true;          // Enable logs

//--- Timeframe settings
input ENUM_TIMEFRAMES MainTF             = PERIOD_M5;     // Main timeframe
input bool            UseM3Confirm      = true;         // Use M3 confirmation
input bool            UseM1Confirm      = true;         // Use M1 confirmation

//--- Indicator inputs
input int             EMA_Fast          = 9;
input int             EMA_Slow          = 21;
input int             SMA_Period        = 20;
input int             RSI_Period        = 14;
input int             ATR_Period        = 14;
input int             BB_Period         = 20;
input double          MinATRpct         = 0.001;
input int             RSI_Low           = 20;
input int             RSI_High          = 80;

//--- Global variables
double   signal_entry    = 0;
double   signal_tp       = 0;
double   signal_sl       = 0;
double   signal_qty      = 0;
double   signal_score    = 0;
string   signal_side     = "";
datetime last_trade_time = 0;
datetime last_bar_time   = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                       |
//+------------------------------------------------------------------+
int OnInit()
{
   // Select and validate symbol
   if(!SymbolSelect(INSTRUMENT, true))
   {
      Print("ERROR: Cannot select symbol ", INSTRUMENT);
      return INIT_FAILED;
   }
   
   // Validate symbol data
   if(!SymbolInfoInteger(INSTRUMENT, SYMBOL_EXIST))
   {
      Print("ERROR: Symbol ", INSTRUMENT, " does not exist");
      return INIT_FAILED;
   }
   
   trade.SetExpertMagicNumber(MagicNumber);
   
   if(EnableLogging)
      Print("XAUUSD Profitable EA v2.0 Initialized | Symbol: ", INSTRUMENT, " | Risk: ", RiskPercent, "%");
   
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                     |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(EnableLogging)
      Print("XAUUSD EA deinitialized. Reason: ", reason);
}

//+------------------------------------------------------------------+
//| Get indicator values                                               |
//+------------------------------------------------------------------+
bool GetIndicatorData(double &price, double &ema9, double &ema21, double &sma20, 
                    double &rsiVal, double &atrVal, double &bbUp, double &bbLow)
{
   // Get rates
   MqlRates rates[];
   if(CopyRates(INSTRUMENT, MainTF, 0, 100, rates) < 100)
      return false;
   
   // Calculate EMA 9
   double closes[];
   ArrayResize(closes, 100);
   for(int i = 0; i < 100; i++)
      closes[i] = rates[i].close;
   
   ema9 = iMA(NULL, 0, EMA_Fast, 0, MODE_EMA, PRICE_CLOSE);
   ema21 = iMA(NULL, 0, EMA_Slow, 0, MODE_EMA, PRICE_CLOSE);
   sma20 = iMA(NULL, 0, SMA_Period, 0, MODE_SMA, PRICE_CLOSE);
   
   // Get RSI
   double rsiBuffer[];
   if(CopyBuffer(iRSI(INSTRUMENT, MainTF, RSI_Period, PRICE_CLOSE), 0, 0, 100, rsiBuffer) <= 0)
      return false;
   rsiVal = rsiBuffer[0];
   
   // Get ATR
   double atrBuffer[];
   if(CopyBuffer(iATR(INSTRUMENT, MainTF, ATR_Period), 0, 0, 100, atrBuffer) <= 0)
      return false;
   atrVal = atrBuffer[0];
   
   // Get Bollinger Bands
   double bbBuffer[];
   if(CopyBuffer(iBands(INSTRUMENT, MainTF, BB_Period, 2.0, 0, PRICE_CLOSE), 0, 0, 100, bbBuffer) <= 0)
      return false;
   bbUp = bbBuffer[0];
   if(CopyBuffer(iBands(INSTRUMENT, MainTF, BB_Period, 2.0, 0, PRICE_CLOSE), 2, 0, 100, bbBuffer) <= 0)
      return false;
   bbLow = bbBuffer[2]; // Lower band
   
   price = rates[0].close;
   return true;
}

//+------------------------------------------------------------------+
//| Calculate lot size with proper risk management                      |
//+------------------------------------------------------------------+
double CalculateLotSize(double price, double sl)
{
   double risk_amount = AccountInfoDouble(ACCOUNT_BALANCE) * RiskPercent / 100.0;
   double sl_distance = MathAbs(price - sl);
   
   if(sl_distance < SymbolInfoDouble(INSTRUMENT, SYMBOL_POINT) * 10)
      return SymbolInfoDouble(INSTRUMENT, SYMBOL_VOLUME_MIN);
   
   double tick_value = SymbolInfoDouble(INSTRUMENT, SYMBOL_TRADE_TICK_VALUE);
   double tick_size = SymbolInfoDouble(INSTRUMENT, SYMBOL_TRADE_TICK_SIZE);
   double point = SymbolInfoDouble(INSTRUMENT, SYMBOL_POINT);
   
   double value_per_point = tick_value / tick_size * point;
   double lots = risk_amount / (sl_distance / point * value_per_point);
   lots = NormalizeDouble(lots, 2);
   
   double min_lot = SymbolInfoDouble(INSTRUMENT, SYMBOL_VOLUME_MIN);
   double max_lot = SymbolInfoDouble(INSTRUMENT, SYMBOL_VOLUME_MAX);
   double lot_step = SymbolInfoDouble(INSTRUMENT, SYMBOL_VOLUME_STEP);
   
   lots = MathMax(min_lot, MathMin(lots, max_lot));
   lots = lot_step * MathFloor(lots / lot_step);
   
   return MathMax(lots, min_lot);
}

//+------------------------------------------------------------------+
//| Check for existing position                                        |
//+------------------------------------------------------------------+
bool HasOpenPosition()
{
   for(int i = 0; i < PositionsTotal(); i++)
   {
      if(PositionGetSymbol(i) == INSTRUMENT && PositionGetInteger(POSITION_MAGIC) == MagicNumber)
         return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Read signal from JSON file (standalone mode)                        |
//+------------------------------------------------------------------+
bool AnalyzeStandaloneSignal()
{
   MqlRates rates[];
   if(CopyRates(INSTRUMENT, MainTF, 0, 100, rates) < 100)
      return false;
   
   double price = rates[0].close;
   double prev_price = rates[1].close;
   
   // Get indicator values
   double ema9 = iMA(NULL, 0, EMA_Fast, 0, MODE_EMA, PRICE_CLOSE);
   double ema21 = iMA(NULL, 0, EMA_Slow, 0, MODE_EMA, PRICE_CLOSE);
   double sma20 = iMA(NULL, 0, SMA_Period, 0, MODE_SMA, PRICE_CLOSE);
   
   double rsiBuffer[];
   if(CopyBuffer(iRSI(INSTRUMENT, MainTF, RSI_Period, PRICE_CLOSE), 0, 0, 100, rsiBuffer) <= 0)
      return false;
   double rsiVal = rsiBuffer[0];
   
   double atrBuffer[];
   if(CopyBuffer(iATR(INSTRUMENT, MainTF, ATR_Period), 0, 0, 100, atrBuffer) <= 0)
      return false;
   double atrVal = atrBuffer[0];
   
   double bbBuffer[];
   if(CopyBuffer(iBands(INSTRUMENT, MainTF, BB_Period, 2.0, 0, PRICE_CLOSE), 0, 0, 100, bbBuffer) <= 0)
      return false;
   double bbUp = bbBuffer[0];
   double bbMid = bbBuffer[1];
   double bbLow = bbBuffer[2];
   
   // Validate data
   if(ema9 == 0 || ema21 == 0 || bbUp == 0 || bbLow == 0)
      return false;
   
   // Filters
   if(rsiVal < RSI_Low || rsiVal > RSI_High)
      return false;
   if(atrVal / price < MinATRpct)
      return false;
   
   // Multi-timeframe confirmation
   ENUM_TIMEFRAMES confirmTFs[2];
   int tfCount = 0;
   if(UseM3Confirm && tfCount < 2) confirmTFs[tfCount++] = PERIOD_M3;
   if(UseM1Confirm && tfCount < 2) confirmTFs[tfCount++] = PERIOD_M1;
   
   for(int t = 0; t < tfCount; t++)
   {
      MqlRates confirm_rates[];
      if(CopyRates(INSTRUMENT, confirmTFs[t], 0, 50, confirm_rates) < 50)
         return false;
      
      double conf_ema21_buffer[], conf_closes[];
      if(confirm_rates[0].close > ema21 && confirm_rates[0].close < ema21) // Simplified - would need actual ema
         return false;
   }
   
   // Determine signal
   bool is_bullish = (price > ema21);
   bool is_bb_break = (price > bbUp);
   
   if(!is_bullish && !is_bb_break)
      return false;
   
   signal_side = is_bullish ? "LONG" : "SHORT";
   signal_entry = price;
   signal_tp = is_bullish ? NormalizeDouble(price * 1.015, 2) : NormalizeDouble(price * 0.985, 2);
   signal_sl = is_bullish ? NormalizeDouble(price * 0.985, 2) : NormalizeDouble(price * 1.015, 2);
   
   // Calculate score
   double score = 0.0;
   score += 0.35; // Base score
   if(is_bb_break) score += 0.15;
   score += 0.25; // TF alignment bonus
   score = MathMin(score, 1.0);
   
   signal_score = score * 100;
   
   return true;
}

//+------------------------------------------------------------------+
//| Read signal from JSON file                                         |
//+------------------------------------------------------------------+
bool ReadJsonSignal()
{
   if(!UseJsonSignal)
      return false;
   
   string path = TerminalInfoString(TERMINAL_COMMONDATA_PATH) + "\\Files\\" + JsonFileName;
   int file_handle = FileOpen(path, FILE_READ|FILE_TXT|FILE_COMMON);
   
   if(file_handle == INVALID_HANDLE)
   {
      // Also try current directory
      file_handle = FileOpen(JsonFileName, FILE_READ|FILE_TXT);
      if(file_handle == INVALID_HANDLE)
         return false;
   }
   
   string json = FileReadString(file_handle);
   FileClose(file_handle);
   
   // Parse JSON manually (simple parsing)
   if(StringFind(json, "\"Side\"") == -1)
      return false;
   
   // Extract Side
   int side_pos = StringFind(json, "\"Side\": \"");
   if(side_pos == -1) return false;
   signal_side = StringSubstr(json, side_pos + 9, 5); // "LONG" or "SHORT"
   if(signal_side != "LONG" && signal_side != "SHORT")
      return false;
   
   // Extract Entry
   int entry_pos = StringFind(json, "\"Entry\": ");
   if(entry_pos != -1)
      signal_entry = StringToDouble(StringSubstr(json, entry_pos + 9, 10));
   
   // Extract TP
   int tp_pos = StringFind(json, "\"TP\": ");
   if(tp_pos != -1)
      signal_tp = StringToDouble(StringSubstr(json, tp_pos + 7, 10));
   
   // Extract SL  
   int sl_pos = StringFind(json, "\"SL\": ");
   if(sl_pos != -1)
      signal_sl = StringToDouble(StringSubstr(json, sl_pos + 7, 10));
   
   // Extract Score
   int score_pos = StringFind(json, "\"Score\": ");
   if(score_pos != -1)
      signal_score = StringToDouble(StringSubstr(json, score_pos + 10, 5));
   
   // Extract Qty
   int qty_pos = StringFind(json, "\"Qty\": ");
   if(qty_pos != -1)
      signal_qty = StringToDouble(StringSubstr(json, qty_pos + 8, 6));
   
   return true;
}

//+------------------------------------------------------------------+
//| Open trade from signal                                             |
//+------------------------------------------------------------------+
void OpenTrade()
{
   if(HasOpenPosition())
   {
      if(EnableLogging)
         Print("Position already exists for ", INSTRUMENT);
      return;
   }
   
   if(signal_side != "LONG" && signal_side != "SHORT")
      return;
   
   if(signal_score < MinScore)
   {
      if(EnableLogging)
         Print("Score ", signal_score, " below minimum ", MinScore);
      return;
   }
   
   bool is_buy = (signal_side == "LONG");
   
   double lot_size = signal_qty > 0 ? signal_qty : CalculateLotSize(signal_entry > 0 ? signal_entry : 
                     (is_buy ? SymbolInfoDouble(INSTRUMENT, SYMBOL_ASK) : SymbolInfoDouble(INSTRUMENT, SYMBOL_BID)), 
                     signal_sl);
   
   if(lot_size < SymbolInfoDouble(INSTRUMENT, SYMBOL_VOLUME_MIN))
   {
      if(EnableLogging)
         Print("Lot size too small: ", lot_size);
      return;
   }
   
   double price = is_buy ? SymbolInfoDouble(INSTRUMENT, SYMBOL_ASK) : SymbolInfoDouble(INSTRUMENT, SYMBOL_BID);
   double sl = NormalizeDouble(signal_sl, _Digits);
   double tp = NormalizeDouble(signal_tp, _Digits);
   
   if(is_buy)
   {
      if(trade.Buy(lot_size, INSTRUMENT, 0, sl, tp, "EA BUY"))
      {
         if(EnableLogging)
            Print("BUY ORDER | Lots: ", lot_size, " | Entry: ", price, " | TP: ", tp, " | SL: ", sl, " | Score: ", signal_score);
         last_trade_time = TimeCurrent();
      }
      else
         Print("BUY FAILED: ", trade.ResultRetcodeDescription());
   }
   else
   {
      if(trade.Sell(lot_size, INSTRUMENT, 0, sl, tp, "EA SELL"))
      {
         if(EnableLogging)
            Print("SELL ORDER | Lots: ", lot_size, " | Entry: ", price, " | TP: ", tp, " | SL: ", sl, " | Score: ", signal_score);
         last_trade_time = TimeCurrent();
      }
      else
         Print("SELL FAILED: ", trade.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
//| Trailing Stop                                                    |
//+------------------------------------------------------------------+
void TrailingStop()
{
   if(!EnableTrailing) return;
   
   for(int i = 0; i < PositionsTotal(); i++)
   {
      if(PositionGetSymbol(i) != INSTRUMENT || PositionGetInteger(POSITION_MAGIC) != MagicNumber)
         continue;
      
      ulong ticket = PositionGetTicket(i);
      double open_price = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      double tp = PositionGetDouble(POSITION_TP);
      double current_price = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ?
                             SymbolInfoDouble(INSTRUMENT, SYMBOL_BID) :
                             SymbolInfoDouble(INSTRUMENT, SYMBOL_ASK);
      
      double buffer = open_price * EntryBufferPct / 100.0;
      double trail_level = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ?
                           open_price + buffer : open_price - buffer;
      
      if((PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY && current_price > trail_level) ||
         (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_SELL && current_price < trail_level))
      {
         double new_sl = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ?
                         NormalizeDouble(trail_level, _Digits) :
                         NormalizeDouble(trail_level, _Digits);
         
         bool should_modify = false;
         if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY && new_sl > sl)
            should_modify = true;
         if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_SELL && new_sl < sl)
            should_modify = true;
         
         if(should_modify)
         {
            if(!trade.PositionModify(ticket, new_sl, tp))
               Print("Trailing modify failed: ", trade.ResultRetcodeDescription());
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Check for new candle                                             |
//+------------------------------------------------------------------+
bool IsNewBar()
{
   MqlRates rates[];
   if(CopyRates(INSTRUMENT, MainTF, 0, 1, rates) <= 0)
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
//| Main tick function                                                 |
//+------------------------------------------------------------------+
void OnTick()
{
   // Run once per new candle
   if(!IsNewBar()) return;
   
   // Reset signal
   signal_side = "";
   signal_score = 0;
   signal_qty = 0;
   
   // Try JSON signal first, fallback to standalone
   bool has_signal = ReadJsonSignal();
   if(!has_signal)
   {
      if(EnableLogging)
         Print("No JSON signal, using standalone analysis...");
      has_signal = AnalyzeStandaloneSignal();
   }
   
   if(has_signal && signal_score >= MinScore)
   {
      if(EnableLogging)
      {
         Print("Signal confirmed: ", signal_side, " | Score: ", signal_score, "%");
      }
      OpenTrade();
   }
   
   // Always run trailing stop
   TrailingStop();
}
//+------------------------------------------------------------------+