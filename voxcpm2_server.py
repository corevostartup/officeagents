#!/usr/bin/env python3
"""Serviço local VoxCPM2 para o OfficeAgents (127.0.0.1:8809).
GET /health -> estado honesto. POST /narrate {text, voice_description?,
reference_wav_path?} -> audio/wav. Modelo carrega uma vez, sob demanda.
"""
import io, json, os, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("VOXCPM_PORT", "8809"))
_model = None
_lock = threading.Lock()
_device = "auto"

def load_model():
    global _model, _device
    with _lock:
        if _model is None:
            import torch
            _device = "mps" if torch.backends.mps.is_available() else "cpu"
            from voxcpm import VoxCPM
            # Mac 8GB: float32 dobra o modelo (9GB) e da MPS OOM.
            # Forca float16 no MPS (metade da memoria).
            if _device == "mps":
                for mod_name in ("voxcpm.model.voxcpm", "voxcpm.model.voxcpm2", "voxcpm.model.utils"):
                    try:
                        import importlib
                        mod = importlib.import_module(mod_name)
                        if hasattr(mod, "pick_runtime_dtype"):
                            mod.pick_runtime_dtype = lambda d, dt: "float16"
                    except Exception as e:
                        print(f"[voxcpm2] patch dtype {mod_name}: {e}", flush=True)
            try:
                _model = VoxCPM.from_pretrained("openbmb/VoxCPM2",
                                                load_denoiser=False,
                                                device=_device, optimize=False)
            except TypeError:
                _model = VoxCPM.from_pretrained("openbmb/VoxCPM2",
                                                load_denoiser=False)
        return _model

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _json(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        if self.path.rstrip("/") in ("/health", ""):
            self._json(200, {"ok": True, "service": "VoxCPM2",
                             "model": "openbmb/VoxCPM2",
                             "loaded": _model is not None,
                             "device": _device})
        else:
            self._json(404, {"ok": False, "error": "rota desconhecida"})
    def do_POST(self):
        if self.path.rstrip("/") != "/narrate":
            return self._json(404, {"ok": False, "error": "rota desconhecida"})
        try:
            data = json.loads(self.rfile.read(
                int(self.headers.get("Content-Length", "0"))) or b"{}")
            text = (data.get("text") or "").strip()
            if not text:
                return self._json(400, {"ok": False, "error": "text vazio"})
            desc = (data.get("voice_description") or "").strip()
            ref = (data.get("reference_wav_path") or "").strip()
            if desc and not ref:
                text = f"({desc}){text}"
            model = load_model()
            kwargs = dict(text=text, cfg_value=2.0, inference_timesteps=10)
            if ref and os.path.isfile(ref):
                kwargs["reference_wav_path"] = ref
            with _lock:
                wav = model.generate(**kwargs)
            import soundfile as sf
            buf = io.BytesIO()
            sf.write(buf, wav, model.tts_model.sample_rate, format="WAV")
            body = buf.getvalue()
            self.send_response(200)
            self.send_header("Content-Type", "audio/wav")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers(); self.wfile.write(body)
        except Exception as e:
            import traceback; traceback.print_exc()
            self._json(500, {"ok": False, "error": f"{type(e).__name__}: {e}"})

if __name__ == "__main__":
    print(f"VoxCPM2 ouvindo em http://127.0.0.1:{PORT}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
