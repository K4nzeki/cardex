# Cardex vision proxy

Keeps the Anthropic API key off the device. The app sends a JPEG to this Worker; the Worker adds the key,
fixes the model/prompt/token limit, rate-limits per IP and returns the result.

## Deploy
```bash
cd worker
npx wrangler login
npx wrangler secret put ANTHROPIC_API_KEY   # use a NEW key; set a monthly spend limit in the Anthropic console
npx wrangler secret put APP_TOKEN           # any long random string, e.g. `openssl rand -hex 32`
npx wrangler deploy                         # prints https://cardex-vision-proxy.<you>.workers.dev
```

## Build the app
```bash
flutter run --dart-define=VISION_PROXY_URL=https://cardex-vision-proxy.<you>.workers.dev \
            --dart-define=VISION_APP_TOKEN=<the APP_TOKEN>
```

## What this does and doesn't protect
- The real API key never ships in the APK.
- `APP_TOKEN` *is* in the APK and can be extracted, so it is only a speed bump. The damage a thief can do with it is
  capped by: fixed model/prompt/`max_tokens`, JPEG-only 1.5 MB limit, per-IP rate limit, and your Anthropic spend limit.
- For stronger guarantees, add Play Integrity / Firebase App Check verification in the Worker.
