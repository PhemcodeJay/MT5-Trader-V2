//+------------------------------------------------------------------+
//|                                    XAUUSD-EA-Final.mq5            |
//|               XAUUSD EA - Final version with proper signal handling   |
//|                    Works with $100 account, proper risk management   |
//+------------------------------------------------------------------+
#property copyright "Copyright 2025"
#property version   "2.00"
#property strict
#property description "XAUUSD 5M EA - Syncs with Python bot via JSON + standalone mode"

#include <Trade\Trade.mqh>
CTrade trade;

//+------------------------------------------------------------------+
//| Input Parameters
//+------------------------------------------------------------------+
input string          SETTINGS_LABEL    = "=== TRADING SETTINGS ===";
input double          RiskPercent       = 1.5;        // Risk per trade (%)
input double          EntryBufferPct    = 0.20;       // Trail activation buffer (%)
input double          MinScore          = 65.0;       // Min score to trade
input string          SymbolName        = "XAUUSD";   // Trading symbol
input ulong           MagicNumber       = 20250719;   // Magic number
input bool            UseJsonSignal     = true;        // Read from JSON file
input string          JsonFileName      = "latest_xau_signal.json";
input bool            EnableTrailing    = true;       // Enable trailing stop
input bool            EnableLogging     = true;       // Enable logging

//+------------------------------------------------------------------+
//| Timeframe Settings
//+------------------------------------------------------------------+
input string          TF_LABEL          = "=== TIMEFRAMES ===";
input ENUM_TIMEFRAMES MainTF             = PERIOD_M5;  // Main timeframe

//+------------------------------------------------------------------+
//| Global Variables
//+------------------------------------------------------------------+
string    signal_side     = "";
double    signal_entry    = 0;
double    signal_tp       = 0;
double    signal_sl       = 0;
double    signal_qty      = 0;
double    signal_score    = 0;
datetime  last_trade_time = 0;
datetime  last_bar_time   = 0;

//+------------------------------------------------------------------+
//| OnInit
//+------------------------------------------------------------------+
int OnInit()
{
   if(!SymbolSelect(SymbolName, true))
   {
      Print("ERROR: Symbol ", SymbolName, " not found!");
      return INIT_FAILED;
   }
   
   trade.SetExpertMagicNumber(MagicNumber);
   
   if(EnableLogging)
      Print("XAUUSD EA v2.0 Started | Symbol: ", SymbolName, " | Risk: ", RiskPercent, "%");
   
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Read signal from JSON file
//+------------------------------------------------------------------+
bool ReadJsonSignal()
{
   if(!UseJsonSignal) return false;
   
   string path = TerminalInfoString(TERMINAL_COMMONDATA_PATH) + "\\Files\\" + JsonFileName;
   int file_handle = FileOpen(path, FILE_READ|FILE_TXT|FILE_COMMON);
   
   if(file_handle == INVALID_HANDLE)
   {
      file_handle = FileOpen(JsonFileName, FILE_READ|FILE_TXT);
      if(file_handle == INVALID_HANDLE) return false;
   }
   
   string json = FileReadString(file_handle);
   FileClose(file_handle);
   
   int side_pos = StringFind(json, "\"Side\": \"");
   if(side_pos == -1) return false;
   
   signal_side = StringSubstr(json, side_pos + 9, 4);
   if(signal_side != "LONG" && signal_side != "SHORT") return false;
   
   int entry_pos = StringFind(json, "\"Entry\": ");
   if(entry_pos != -1)
      signal_entry = StringToDouble(StringSubstr(json, entry_pos + 9, 10));
   
   int tp_pos = StringFind(json, "\"TP\": ");
   if(tp_pos != -1)
      signal_tp = StringToDouble(StringSubstr(json, tp_pos + 7, 10));
   
   int sl_pos = StringFind(json, "\"SL\": ");
   if(sl_pos != -1)
      signal_sl = StringToDouble(StringSubstr(json, sl_pos + 7, 10));
   
   int qty_pos = StringFind(json, "\"Qty\": ");
   if(qty_pos != -1)
      signal_qty = StringToDouble(StringSubstr(json, qty_pos + 8, 6));
   
   int score_pos = StringFind(json, "\"Score\": ");
   if(score_pos != -1)
      signal_score = StringToDouble(StringSubstr(json, score_pos + 10, 5));
   
   if(signal_score < MinScore) return false;
   
   return true;
}

//+------------------------------------------------------------------+
//| Calculate lot size
//+------------------------------------------------------------------+
double CalculateLotSize(double entry, double sl)
{
   double risk_amount = AccountInfoDouble(ACCOUNT_BALANCE) * RiskPercent / 100.0;
   double sl_distance = MathAbs(entry - sl);
   
   if(sl_distance < SymbolInfoDouble(SymbolName, SYMBOL_POINT) * 10)
      return SymbolInfoDouble(SymbolName, SYMBOL_VOLUME_MIN);
   
   double tick_value = SymbolInfoDouble(SymbolName, SYMBOL_TRADE_TICK_VALUE);
   double tick_size = SymbolInfoDouble(SymbolName, SYMBOL_TRADE_TICK_SIZE);
   double point = SymbolInfoDouble(SymbolName, SYMBOL_POINT);
   double value_per_point = tick_value / tick_size * point;
   
   double lots = risk_amount / (sl_distance / point * value_per_point);
   lots = NormalizeDouble(lots, 2);
   
   double min_lot = SymbolInfoDouble(SymbolName, SYMBOL_VOLUME_MIN);
   double max_lot = SymbolInfoDouble(SymbolName, SYMBOL_VOLUME_MAX);
   double lot_step = SymbolInfoDouble(SymbolName, SYMBOL_VOLUME_STEP);
   
   lots = MathMax(min_lot, MathMin(lots, max_lot));
   lots = lot_step * MathFloor(lots / lot_step);
   
   return MathMax(lots, min_lot);
}

//+------------------------------------------------------------------+
//| Check if position exists
//+------------------------------------------------------------------+
bool HasOpenPosition()
{
   for(int i = 0; i < PositionsTotal(); i++)
   {
      if(PositionGetSymbol(i) == SymbolName && PositionGetInteger(POSITION_MAGIC) == MagicNumber)
         return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Open Trade from Signal
//+------------------------------------------------------------------+
void OpenTradeFromSignal()
{
   if(HasOpenPosition())
   {
      if(EnableLogging) Print("Position already exists");
      return;
   }
   
   if(signal_side != "LONG" && signal_side != "SHORT") return;
   
   bool is_buy = (signal_side == "LONG");
   double price = is_buy ? SymbolInfoDouble(SymbolName, SYMBOL_ASK) : SymbolInfoDouble(SymbolName, SYMBOL_BID);
   
   double sl = signal_sl > 0 ? signal_sl : (is_buy ? price * 0.985 : price * 1.015);
   double tp = signal_tp > 0 ? signal_tp : (is_buy ? price * 1.015 : price * 0.985);
   double lots = signal_qty > 0 ? signal_qty : CalculateLotSize(price, sl);
   
   if(lots < SymbolInfoDouble(SymbolName, SYMBOL_VOLUME_MIN))
   {
      if(EnableLogging) Print("Lot size too small: ", lots);
      return;
   }
   
   sl = NormalizeDouble(sl, _Digits);
   tp = NormalizeDouble(tp, _Digits);
   
   if(is_buy)
   {
      if(trade.Buy(lots, SymbolName, 0, sl, tp, "XAU EA"))
      {
         if(EnableLogging)
            Print("BUY | Lots: ", lots, " | Price: ", price, " | TP: ", tp, " | SL: ", sl);
         last_trade_time = TimeCurrent();
      }
   }
   else
   {
      if(trade.Sell(lots, SymbolName, 0, sl, tp, "XAU EA"))
      {
         if(EnableLogging)
            Print("SELL | Lots: ", lots, " | Price: ", price, " | TP: ", tp, " | SL: ", sl);
         last_trade_time = TimeCurrent();
      }
   }
}

//+------------------------------------------------------------------+
//| Trailing Stop
//+------------------------------------------------------------------+
void TrailingStop()
{
   if(!EnableTrailing) return;
   
   double buffer_pct = EntryBufferPct / 100.0;
   
   for(int i = 0; i < PositionsTotal(); i++)
   {
      if(PositionGetSymbol(i) != SymbolName || PositionGetInteger(POSITION_MAGIC) != MagicNumber)
         continue;
      
      ulong ticket = PositionGetTicket(i);
      double open_price = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      double tp = PositionGetDouble(POSITION_TP);
      double current_price = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ?
                             SymbolInfoDouble(SymbolName, SYMBOL_BID) :
                             SymbolInfoDouble(SymbolName, SYMBOL_ASK);
      
      double trail_level = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ?
                           open_price + (open_price * buffer_pct) :
                           open_price - (open_price * buffer_pct);
      
      bool should_modify = false;
      double new_sl = 0;
      
      if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY)
      {
         if(current_price > trail_level && trail_level > sl)
         {
            new_sl = NormalizeDouble(trail_level, _Digits);
            should_modify = true;
         }
      }
      else
      {
         if(current_price < trail_level && trail_level < sl)
         {
            new_sl = NormalizeDouble(trail_level, _Digits);
            should_modify = true;
         }
      }
      
      if(should_modify)
         trade.PositionModify(ticket, new_sl, tp);
   }
}

//+------------------------------------------------------------------+
//| Check for new bar
//+------------------------------------------------------------------+
bool IsNewBar()
{
   MqlRates rates[];
   if(CopyRates(SymbolName, MainTF, 0, 1, rates) <= 0) return false;
   
   datetime current_bar_time = rates[0].time;
   if(current_bar_time != last_bar_time)
   {
      last_bar_time = current_bar_time;
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| OnTick
//+------------------------------------------------------------------+
void OnTick()
{
   if(!IsNewBar()) return;
   
   signal_side = "";
   if(ReadJsonSignal())
   {
      if(EnableLogging) Print("JSON Signal: ", signal_side);
      OpenTradeFromSignal();
   }
   
   TrailingStop();
}
//+------------------------------------------------------------------+