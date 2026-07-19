# MT5-Trader: Professional XAUUSD Expert Advisor

A complete trading system for MetaTrader 5 with signal generation, ML integration, and professional risk management.

## 📁 Project Structure

```
MT5-Trader/
├── XAUUSD-Profitable-EA.mq5    # Main professional EA (recommended)
├── XAUUSD-100-EA.mq5           # Fixed EA with JSON integration
├── XAU-USDT.mq5                # Simplified EA version
├── expert-advisor.mq5            # Hybrid EA (ML + Indicator)
├── Indicator.mq5                 # Signal indicator for EA
├── XAUUSDbot.py                  # MT5 direct signal scanner
├── bot.py                        # Bybit signal scanner (multi-symbol)
├── ml.py                         # ML signal generator
├── server.py                     # FastAPI backend server
└── README.md                     # This file
```

## 🔧 Issues Fixed

### All MQ5 Files:
1. **XAUUSD-100-EA.mq5 & XAU-USDT.mq5**:
   - Fixed typo: `"SHOR"` → `"SHORT"` (line 71)
   - Fixed FileOpen path to use `TERMINAL_COMMONDATA_PATH`
   - Fixed trailing stop logic (was same value for buy/sell)
   - Fixed candle timing detection (was unreliable minute-based)

2. **expert-advisor.mq5**:
   - Fixed `SymbolInfoDouble(SYMBOL, ...)` to use actual variable
   - Fixed `PositionSelect(SYMBOL)` to proper position checking
   - Added proper symbol validation in OnInit
   - Added position existence check before trading

3. **Indicator.mq5**:
   - Fixed overlapping buy/sell conditions
   - Now requires clear signal separation before generating arrows

### Python Files:
1. **bot.py**:
   - Fixed syntax error in `atr()` function (missing bracket)
   - Fixed trailing buffer formula for SHORT positions
   - Fixed `min()` usage with tuple (invalid in Python)
   - Fixed margin calculation logic

2. **ml.py**:
   - Added dynamic MT5 path detection
   - Added fallback signal generation when model unavailable
   - Added proper error handling

3. **server.py**:
   - Fixed integer division syntax error
   - Added MT5 folder integration for EA signals

## 🚀 Setup Instructions

### 1. MT5 Terminal Setup

1. Copy the EA files to your MT5 `MQL5/Experts/` folder:
   - `XAUUSD-Profitable-EA.mq5` (recommended)
   - `Indicator.mq5` to `MQL5/Indicators/`

2. In MT5 Navigator, compile the files

3. Attach the EA to an XAUUSD chart (any timeframe)

4. Configure parameters:
   - `SymbolName`: "XAUUSD"
   - `RiskPercent`: 1.5 (1.5% risk per trade)
   - `MinScore`: 65 (minimum signal quality)
   - `UseJsonSignal`: true (read signals from JSON)

### 2. Python Backend Setup

```bash
pip install MetaTrader5 requests fpdf fastapi uvicorn

# Run the MT5 signal scanner
python XAUUSDbot.py

# Or run the Bybit scanner (no MT5 connection needed)
python bot.py

# Run the ML signal generator
python ml.py

# Run the backend server
uvicorn server:app --port 8000 --reload
```

### 3. JSON Signal Format

The EA expects `latest_xau_signal.json` in MT5 Files folder:

```json
{
    "Side": "LONG" or "SHORT",
    "Entry": 1920.50,
    "TP": 1925.00,
    "SL": 1915.00,
    "Trail": 1915.50,
    "Qty": 0.02,
    "Score": 75.0
}
```

## 📊 Strategy Logic

The EA uses:
- **EMA 9/21 crossover** for trend direction
- **RSI 14** for overbought/oversold filtering
- **Bollinger Bands** for breakouts
- **ATR 14** for volatility filter
- **Multi-timeframe confirmation** (M5/M3/M1)
- **Risk-based position sizing** (1.5% per trade)
- **Trailing stop** (activates after buffer)

## ⚙️ Risk Management

- **Stop Loss**: 1.5% from entry
- **Take Profit**: 1.5% from entry  
- **Risk per trade**: 1.5% of account
- **Max lot size**: 0.05 (configurable)
- **Min lot size**: broker minimum

## 🔄 Architecture

```
Python Scanner (XAUUSDbot.py) --> JSON File --> EA (XAUUSD-Profitable-EA.mq5) --> MT5 Trades
         |
         --> Notifications (Discord/Telegram)
         --> PDF Reports
```

## 📝 Notes

- The EA runs once per candle to avoid multiple entries
- Signals must have score >= MinScore (default 65)
- EA will not open multiple positions on same symbol
- Trailing stop activates when price moves favorably

## ⚠️ Disclaimer

This is educational software. Trade at your own risk. Past performance does not guarantee future results.