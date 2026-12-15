import sys, json, base64, io

sys.stdout.reconfigure(encoding="utf-8")

from rapidocr_onnxruntime import RapidOCR

engine = RapidOCR()
print("READY", flush=True)


def read_path(raw_bytes):
    """收到的可能是 base64（新协议）或各种编码的原始路径（兼容旧版）"""
    s = raw_bytes.strip()
    if not s:
        return ""
    # 新协议：base64(UTF8)，纯 ASCII，不会因为安装路径有中文而乱码
    try:
        return base64.b64decode(s, validate=True).decode("utf-8")
    except Exception:
        pass
    # 旧协议：直接是路径，挨个编码试
    for enc in ("utf-8", "gbk", "cp936", "latin-1"):
        try:
            return s.decode(enc)
        except Exception:
            continue
    return ""


for raw in sys.stdin.buffer:
    path = read_path(raw)
    if not path:
        continue
    try:
        res, _ = engine(path)
        out = []
        for it in (res or []):
            box, text, score = it[0], it[1], it[2]
            xs = [p[0] for p in box]
            ys = [p[1] for p in box]
            out.append({
                "x": int(min(xs)), "y": int(min(ys)),
                "w": int(max(xs) - min(xs)), "h": int(max(ys) - min(ys)),
                "t": text, "s": round(float(score), 3),
            })
        print(json.dumps(out, ensure_ascii=False), flush=True)
    except Exception as e:
        print(json.dumps({"error": str(e)}, ensure_ascii=False), flush=True)
