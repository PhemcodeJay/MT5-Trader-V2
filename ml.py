import time
import os
import MetaTrader5 as mt5
import numpy as np
from datetime import datetime, timezone, timedelta

# === CONFIGURATION ===
SYMBOL = "XAUUSD"
MIN_SCORE = 0.55  # Minimum probability to generate signal

# === ML MODEL SETUP ===
try:
    from tensorflow.keras.models import load_model
    MODEL_AVAILABLE = True
except ImportError:
    MODEL_AVAILABLE = False
    print("Warning: TensorFlow not available. Using fallback signal generation.")

# Load model if available
model = None
if MODEL_AVAILABLE:
    try:
        model = load_model("xau_model.h5")
        print("ML Model loaded successfully")
    except Exception as e:
        print(f"Warning: Could not load model: {e}. Using fallback.")
        MODEL_AVAILABLE = False

# === MT5 INITIALIZATION ===
def init_mt5():
    if mt5.initialize():
        print("MT5 initialized successfully")
        return True
    return False

# === INDICATORS ===
def ema(values, period):
    if len(values) < period: return None
    k = 2 / (period + 1)
    ema_val = sum(values[:period]) / period
    for p in values[period:]:
        ema_val = p * k + ema_val * (1 - k)
    return ema_val

def sma(values, period):
    if len(values) < period: return None
    return sum(values[-period:]) / period

def rsi(prices, period=14):
    if len(prices) < period + 1: return None
    gains = losses = 0
    for i in range(1, period + 1):
        diff = prices[i] - prices[i-1]
        if diff > 0: gains += diff
        else: losses -= diff
    avg_gain = gains / period
    avg_loss = losses / period if losses > 0 else 1e-10
    return 100 - (100 / (1 + avg_gain / avg_loss))

def get_rates(tf, count=100):
    if not mt5.initialize():
        return []
    rates = mt5.copy_rates_from_pos(SYMBOL, tf, 0, count)
    if rates is None or len(rates) == 0:
        return []
    return rates

def extract_features():
    """Extract market features for ML prediction"""
    rates = get_rates(mt5.TIMEFRAME_M5)
    if len(rates) < 50:
        return None
    
    closes = [r.close for r in rates]
    highs = [r.high for r in rates]
    lows = [r.low for r in rates]
    volumes = [r.tick_volume for r in rates]
    
    current_price = closes[-1]
    ema9 = ema(closes, 9)
    ema21 = ema(closes, 21)
    sma20 = sma(closes, 20)
    rsi_val = rsi(closes)
    
    # Calculate ATR
    atr_val = None
    if len(rates) >= 15:
        trs = []
        for i in range(1, 15):
            tr = max(highs[i] - lows[i], abs(highs[i] - closes[i-1]), abs(lows[i] - closes[i-1]))
            trs.append(tr)
        atr_val = sum(trs) / len(trs)
    
    if None in (ema9, ema21, sma20, rsi_val, atr_val):
        return None
    
    return [current_price, ema9, ema21, rsi_val, atr_val or 0, volumes[-1]]

# === ML SIGNAL GENERATION ===
def ml_predict(features):
    if MODEL_AVAILABLE and model is not None:
        X = np.array(features).reshape(1, -1)
        prob = model.predict(X)[0][0]
        return "LONG" if prob > 0.5 else "SHORT" if prob < 0.5 else None
    else:
        # Fallback: Use technical analysis when model not available
        return fallback_signal(features)

def fallback_signal(features):
    """Simple technical analysis fallback when ML model unavailable"""
    price, ema9, ema21, rsi_val, atr_val, volume = features
    
    # Basic trend detection
    if price > ema21 and rsi_val > 50:
        return "LONG"
    elif price < ema21 and rsi_val < 50:
        return "SHORT"
    return None

# === WRITE SIGNAL TO MT5 ===
def write_signal(signal, score=75.0):
    """Write signal to MT5 shared files folder"""
    # Get MT5 common data path
    mt5_path = os.path.join(os.environ.get('APPDATA', ''), 'MetaQuotes', 'Terminal', 'Common', 'Files')
    
    # Try alternative paths if default doesn't exist
    if not os.path.exists(mt5_path):
        mt5_path = os.path.join(os.environ.get('APPDATA', ''), 'MetaQuotes', 'Terminal')
        # Try to find Files folder
        for root, dirs, files in os.walk(mt5_path):
            if 'Files' in dirs:
                mt5_path = os.path.join(root, 'Files')
                break
    
    if not os.path.exists(mt5_path):
        print(f"Warning: Could not find MT5 Files folder at {mt5_path}")
        # Write to current directory as fallback
        mt5_path = "."
    
    # Create signal data for EA
    signal_data = {
        'Side': signal,
        'Entry': features[-1] if features else 0,  # price from features
        'TP': 0,
        'SL': 0,
        'Trail': 0,
        'Qty': 0,
        'Score': score
    }
    
    # Write to JSON file
    json_path = os.path.join(mt5_path, "latest_xau_signal.json")
    try:
        import json as js
        with open(json_path, "w") as f:
            js.dump(signal_data, f, indent=2)
        print(f"Signal written to {json_path}")
    except Exception as e:
        print(f"Error writing signal: {e}")
    
    # Also write simple signal.txt for legacy EA support
    txt_path = os.path.join(mt5_path, "signal.txt")
    try:
        with open(txt_path, "w") as f:
            f.write(signal)
        print(f"Signal written to {txt_path}")
    except Exception as e:
        print(f"Error writing signal.txt: {e}")

# === MAIN LOOP ===
if __name__ == "__main__":
    print("ML Signal Generator Started")
    
    while True:
        try:
            features = extract_features()
            if features:
                signal = ml_predict(features)
                if signal:
                    score = 75.0
                    write_signal(signal, score)
                    print(f"ML Signal: {signal} (features: {features[:4]})")
                else:
                    print("No clear ML signal")
            else:
                print("Waiting for market data...")
            
            time.sleep(60)
            
        except KeyboardInterrupt:
            print("\nML Generator stopped")
            mt5.shutdown()
            break
        except Exception as e:
            print(f"Error: {e}")
            time.sleep(60)