#!/usr/bin/env python3
"""Kokoro-82M local (ONNX int8): narração pt-BR rápida, Apache-2.0.
GET /health, POST /narrate {text, voice=pm_alex|pm_santa|pf_dora, lang=pt-br} -> wav."""
import io, json, os, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BASE = os.path.dirname(os.path.abspath(__file__))
MODEL = os.path.join(BASE, "kokoro-v1.0.int8.onnx")
VOICES = os.path.join(BASE, "voices-v1.0.bin")
PORT = int(os.environ.get("KOKORO_PORT", "8810"))
_lock = threading.Lock()
_kokoro = None

def get_kokoro():
    global _kokoro
    if _kokoro is None:
        from kokoro_onnx import Kokoro
        _kokoro = Kokoro(MODEL, VOICES)
    return _kokoro

class H(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        print(time.strftime("%H:%M:%S"), fmt % args, flush=True)
    def do_GET(self):
        if self.path == "/health":
            body = json.dumps({"ok": True, "service": "kokoro",
                               "model": "Kokoro-82M int8",
                               "loaded": _kokoro is not None,
                               "voices": ["pm_alex", "pm_santa", "pf_dora"]}).encode()
            self.send_response(200); self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body))); self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(404); self.end_headers()
    def do_POST(self):
        if self.path != "/narrate":
            self.send_response(404); self.end_headers(); return
        try:
            n = int(self.headers.get("Content-Length", "0"))
            req = json.loads(self.rfile.read(n) or b"{}")
            text = (req.get("text") or "").strip()
            voice = req.get("voice") or "pm_alex"
            if voice not in ("pm_alex", "pm_santa", "pf_dora"):
                voice = "pm_alex"
            if not text:
                raise ValueError("texto vazio")
            import soundfile as sf
            t0 = time.time()
            with _lock:
                samples, sr = get_kokoro().create(text, voice=voice, speed=1.0, lang="pt-br")
            buf = io.BytesIO(); sf.write(buf, samples, sr, format="WAV")
            data = buf.getvalue()
            print(f"narrate voice={voice} chars={len(text)} bytes={len(data)} "
                  f"sr={sr} secs={time.time()-t0:.2f}", flush=True)
            self.send_response(200); self.send_header("Content-Type", "audio/wav")
            self.send_header("Content-Length", str(len(data))); self.end_headers()
            self.wfile.write(data)
        except Exception as e:
            import traceback; traceback.print_exc()
            body = json.dumps({"error": str(e)}).encode()
            self.send_response(500); self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body))); self.end_headers()
            self.wfile.write(body)

if __name__ == "__main__":
    get_kokoro()  # carrega já: health loaded=true e 1ª frase rápida
    print(f"Kokoro em 127.0.0.1:{PORT}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
