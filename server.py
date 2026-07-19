# server.py
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
import requests
import json
import os
import threading
import time
from datetime import datetime
from pathlib import Path

app = FastAPI(title="Golden Lion Backend")

# Allow frontend to connect
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

LATEST_FILE = Path("latest_signals.json")
MT5_SIGNAL_FILE = Path("latest_xau_signal.json")
SCAN_LOCK_FILE = Path("scan.lock")

# === Get candles from Bybit ===
def get_bybit_candles(symbol: str = "XAUUSDT", interval: str = "5", limit: int = 200):
    try:
        url = "https://api.bybit.com/v5/market/kline"
        params = {
            "category": "linear",
            "symbol": symbol,
            "interval": interval,
            "limit": limit
        }
        r = requests.get(url, params=params, timeout=10)
        r.raise_for_status()
        data = r.json()
        if data.get("retCode") != 0:
            return []

        klines = data["result"]["list"]
        return [{
            "time": int(k[0]) // 1000,
            "open": float(k[1]),
            "high": float(k[2]),
            "low": float(k[3]),
            "close": float(k[4])
        } for k in reversed(klines)]
    except Exception as e:
        print(f"[Candle Error] {symbol}: {e}")
        return []


# === Scan and save signals for EA ===
def run_scanner_and_save():
    if SCAN_LOCK_FILE.exists():
        print("Scan already running...")
        return

    SCAN_LOCK_FILE.touch()
    try:
        print(f"[{datetime.now().strftime('%H:%M:%S')}] Starting scan...")
        
        from bot import analyze, SYMBOLS_TO_SCAN

        signals = []
        for sym in SYMBOLS_TO_SCAN:
            sig = analyze(sym)
            if sig:
                signals.append(sig)

        # Save all signals for dashboard
        if signals:
            signals.sort(key=lambda x: x["Score"], reverse=True)
            with open(LATEST_FILE, "w") as f:
                json.dump(signals, f, indent=2)
            print(f"Found {len(signals)} signals saved!")
        else:
            LATEST_FILE.write_text("[]")
            print("No signals found.")
        
        # Save XAU signal specifically for EA (in MT5 Files folder path)
        xau_signal = next((s for s in signals if s.get("Symbol") == "XAUUSDT"), None)
        if xau_signal:
            # Try to save to MT5 folder
            mt5_path = os.path.join(os.environ.get('APPDATA', ''), 'MetaQuotes', 'Terminal', 'Common', 'Files')
            if os.path.exists(mt5_path):
                ea_signal = {
                    "Side": xau_signal["Side"],
                    "Entry": xau_signal["Entry"],
                    "TP": xau_signal["TP"],
                    "SL": xau_signal["SL"],
                    "Trail": xau_signal["Trail"],
                    "Qty": xau_signal["Margin"],
                    "Score": xau_signal["Score"]
                }
                with open(os.path.join(mt5_path, "latest_xau_signal.json"), "w") as f:
                    json.dump(ea_signal, f, indent=2)
                print(f"XAU signal saved for EA")

    except Exception as e:
        print(f"[Scanner Error] {e}")
        LATEST_FILE.write_text("[]")
    finally:
        SCAN_LOCK_FILE.unlink(missing_ok=True)


# === API Endpoints ===
@app.get("/candles")
async def get_candles(symbol: str = "XAUUSDT", interval: str = "5"):
    candles = get_bybit_candles(symbol, interval)
    return {"candles": candles}


@app.get("/latest_signals")
async def latest_signals():
    if LATEST_FILE.exists():
        try:
            with open(LATEST_FILE) as f:
                return json.load(f)
        except:
            pass
    return []


@app.post("/trigger_scan")
async def trigger_scan():
    thread = threading.Thread(target=run_scanner_and_save, daemon=True)
    thread.start()
    
    return JSONResponse({
        "status": "scan_started",
        "message": "Scanning XAUUSDT, BTCUSDT, ETHUSDT...",
        "timestamp": datetime.now().isoformat()
    })


# Auto-scan every 15 minutes
def auto_scanner():
    while True:
        time.sleep(900)
        if not SCAN_LOCK_FILE.exists():
            print("Auto-scan triggered...")
            run_scanner_and_save()

threading.Thread(target=auto_scanner, daemon=True).start()

print("Golden Lion Backend Running -> http://localhost:8000")