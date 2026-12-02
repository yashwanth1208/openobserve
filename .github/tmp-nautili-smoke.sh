#!/usr/bin/env bash
# Temporary: proves the Nautili key works on /v1/messages. Logs are public, so it prints no key characters, no headers, no account ids.
set -uo pipefail

BASE_URL="${NAUTILI_BASE_URL:-https://shared.gateway.nautili.ai/v1}"
MODEL="${NAUTILI_MODEL:-claude-sonnet-5-5}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail=0

check_key() {
  local key="${ANTHROPIC_REVIEW_API_KEY-}"
  if [ -z "$key" ]; then
    echo "::error::ANTHROPIC_REVIEW_API_KEY is empty: the NAUTILI_REVIEW_API_KEY secret is unset or not readable by this workflow"
    exit 1
  fi
  local trimmed
  trimmed="$(printf '%s' "$key" | tr -d '[:space:]')"
  echo "key length: ${#key}"
  case "$key" in sk-dz-*) echo "starts with sk-dz-: yes" ;; *) echo "starts with sk-dz-: no" ;; esac
  if [ "$trimmed" != "$key" ]; then echo "contains whitespace or newline: yes"; else echo "contains whitespace or newline: no"; fi
  # Documented shape: sk-dz- plus 43 base62 characters.
  if printf '%s' "$trimmed" | LC_ALL=C grep -Eq '^sk-dz-[A-Za-z0-9]{43}$'; then echo "matches sk-dz-<43 base62>: yes"; else echo "matches sk-dz-<43 base62>: no"; fi
}

# Prints status, error, model and usage from a saved response; never echoes raw bodies.
summarize() {
  python3 -I - "$1" "$2" <<'PY'
import json, re, sys
status, path = sys.argv[1], sys.argv[2]
raw = open(path, encoding="utf-8", errors="replace").read()
redact = lambda s: re.sub(r"sk-[A-Za-z0-9_-]{6,}|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", "<redacted>", str(s))[:300]
print(f"HTTP status: {status}")
events, model, usage, stop, text_chars, thinking_blocks = [], None, {}, None, 0, 0
for line in raw.splitlines():
    if line.startswith("data:"):
        try:
            events.append(json.loads(line[5:].strip()))
        except ValueError:
            pass
if not events:
    try:
        events = [json.loads(raw)]
    except ValueError:
        print(f"unparseable body ({len(raw)} bytes)")
        sys.exit(0)
for ev in events:
    if not isinstance(ev, dict):
        continue
    kind = ev.get("type")
    if kind == "error" or "error" in ev:
        err = ev.get("error") if isinstance(ev.get("error"), dict) else {}
        print(f"error type: {redact(err.get('type'))}  code: {redact(err.get('code'))}")
        print(f"error message: {redact(err.get('message'))}")
        if isinstance(ev.get("dz_upstream"), (dict, str)):
            print(f"upstream detail: {redact(json.dumps(ev['dz_upstream']))}")
    if kind == "message_start":
        msg = ev.get("message", {})
        model = msg.get("model")
        usage.update(msg.get("usage") or {})
    elif kind == "message_delta":
        usage.update(ev.get("usage") or {})
        stop = (ev.get("delta") or {}).get("stop_reason", stop)
    elif kind == "content_block_start" and (ev.get("content_block") or {}).get("type") in ("thinking", "redacted_thinking"):
        thinking_blocks += 1
    elif kind == "content_block_delta" and (ev.get("delta") or {}).get("type") == "text_delta":
        text_chars += len(ev["delta"].get("text", ""))
    elif kind == "message":
        model = ev.get("model")
        usage.update(ev.get("usage") or {})
        stop = ev.get("stop_reason")
if model or usage:
    keep = ("input_tokens", "output_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")
    print(f"response model: {model}  stop_reason: {stop}  text chars: {text_chars}  thinking blocks: {thinking_blocks}")
    print("usage: " + ", ".join(f"{k}={usage.get(k)}" for k in keep))
PY
}

call() {
  local name="$1" body="$2" out="$work/$1.sse" status
  status="$(curl -sS -N --max-time 180 -o "$out" -w '%{http_code}' "$BASE_URL/messages" \
    -H "x-api-key: $ANTHROPIC_REVIEW_API_KEY" \
    -H "anthropic-version: 2023-06-01" \
    -H "content-type: application/json" \
    --data-binary "@$body")" || status="curl-failed"
  echo "--- $name"
  summarize "$status" "$out"
  [ "$status" = "200" ] || fail=1
  [ -s "$out" ] && ! grep -q '"type": *"error"' "$out" || fail=1
}

build_bodies() {
  python3 -I - "$MODEL" "$work" <<'PY'
import json, sys
model, work = sys.argv[1], sys.argv[2]
base = {"model": model, "max_tokens": 2048, "stream": True,
        "thinking": {"type": "adaptive"}, "output_config": {"effort": "high"}}
plain = dict(base, messages=[{"role": "user", "content": "Reply with the single word: pong"}])
json.dump(plain, open(f"{work}/plain.json", "w"))
# Well above every model's minimum cacheable prefix, so a second identical call must read it back.
rule = "Rule {n}: a code reviewer reports only defects it can tie to a changed line, cites the file and line, and never guesses. "
system = "".join(rule.format(n=i) for i in range(1, 400))
cached = dict(base, system=[{"type": "text", "text": system, "cache_control": {"type": "ephemeral"}}],
              messages=[{"role": "user", "content": "How many rules are there? Reply with the number only."}])
json.dump(cached, open(f"{work}/cached.json", "w"))
PY
}

check_key
build_bodies
echo "endpoint: $BASE_URL/messages  model: $MODEL  thinking: adaptive  effort: high"
call plain "$work/plain.json"
call cache-write "$work/cached.json"
call cache-read "$work/cached.json"
[ "$fail" = 0 ] || echo "::error::at least one /v1/messages call failed; see the HTTP status and error lines above"
exit "$fail"
