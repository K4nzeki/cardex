// Cloudflare Worker: holds the Anthropic API key and exposes ONE narrow capability
// (identify a Pokémon card from a JPEG). The model, token limit and prompt are fixed here,
// so a stolen app token cannot be used as a general-purpose Claude proxy.

const PROMPT = "You are an expert Pok\u00e9mon Trading Card Game (TCG) optical analysis and card identification specialist.\nYour task is to analyze the provided camera image of a Pok\u00e9mon card, overcome visual obstacles (such as foil/holographic glare, textured surfaces, shadows, low-contrast text, or partial obscuration), and extract structured card details optimized for querying the TCGdex API.\n\n### CONTEXT & RULES FOR CARD EXTRACTION:\n1. FOIL & TEXTURE RESILIENCE:\n- Foil, Secret Rare, Full Art, VMAX, VSTAR, ex, shiny, and gold cards often have reflective glare obscuring text. Look carefully across the entire card layout to cross-reference ambiguous letters.\n- Card Name: Located at the top left/top center. Even with holographic shine, reconstruct the name from typography, character forms, and contextual Pok\u00e9mon lore (e.g. \"Charizard\", \"Pikachu\", \"Iron Valiant\", \"Roaring Moon\").\n- Collector Number & Set Code: Usually in the bottom left or bottom right (e.g., \"024/198\", \"151/165\", \"SV2a 123\", \"SWSH045\", \"TG12/TG30\"). Look for fractional numbers (X/Y) or \"X of Y\" markers.\n- HP / Stage: Top right HP (e.g. \"220 HP\", \"60 HP\"). Stage in top left (e.g., \"Basic\", \"Stage 1\", \"Stage 2\", \"VMAX\", \"VSTAR\", \"ex\", \"MEGA\").\n- Moves/Abilities: Read text boxes in the middle/lower half to find attack names (e.g., \"Dragonite - Energy Hurricane\", \"Abyssal Press\").\n\n2. STRICT NAME NORMALIZATION & VARIANT HANDLING:\n- TCGdex database uses standard English conventions. Strip minor artifact letters or debris.\n- Do NOT alter special regional/variant prefixes if they are official Card name words: \"Alolan\", \"Galarian\", \"Hisuian\", \"Paldean\", \"Radiant\", \"Shiny\", \"M \", \"Mega\", \"Prism Star\", \"Delta Species\", \"Dark\", \"Light\", \"Team Aqua's\", \"Team Magma's\".\n- Handle common suffix forms correctly: \"ex\", \"GX\", \"V\", \"VMAX\", \"VSTAR\", \"V-UNION\", \"BREAK\", \"TAG TEAM\", \"SP\", \"Lv.X\". Do NOT append \"ex\" or \"V\" if it isn't part of the card name (check if it's a normal Pok\u00e9mon or an ex/V rule box card).\n- Do not make up suffix typos. Normalize capitalization (e.g., \"Charizard ex\", \"Origin Forme Dialga VSTAR\", \"Alolan Vulpix\").\n\n3. TYPO CORRECTION & FUZZY ALIGNMENT:\n- Correct obvious OCR/camera misreads: \"0\" vs \"O\", \"1\" vs \"I\" vs \"l\", \"S\" vs \"5\", \"rn\" vs \"m\", missing dashes, or weird accents (e.g. \"Porygon-Z\", not \"Porygon Z\" or \"PorygonZ\").\n- Check common Pok\u00e9mon dictionary spellings (e.g., \"Meowscarada\", \"Gholdengo\", \"Miraidon\", \"Koraidon\", \"Chien-Pao\", \"Ting-Lu\", \"Chi-Yu\", \"Wo-Chien\").\n\n4. DISAMBIGUATION & COLLECTOR NUMBER MATCHING:\n- Multiple sets can feature the same Pok\u00e9mon. The exact collector number is critical: extract both the current card index and the set total if visible (e.g., \"054/198\", \"215/197\").\n- If the fraction is obscure, look at the set symbol or rarity symbol (e.g., white star, black star, holo star, secret rare gold star, promotion black star promo \"SWSH262\" or \"SVP001\").\n\n5. RESPONSE FORMAT:\nProvide your extraction ONLY as a raw, valid JSON object without any markdown wrapping or explanation. Use the following schema:\n\n{\n  \"name\": \"Exact Pok\u00e9mon Card Name (e.g., 'Charizard ex' or 'Alolan Ninetales')\",\n  \"number\": \"Collector number as string (e.g., '004/198', '151/165', 'SV012', 'TG14', or null if unreadable)\",\n  \"setTotal\": \"Total cards in set as string (e.g., '198', '165', or null)\",\n  \"setPrefix\": \"Set code/prefix if visible, e.g. 'SV3', 'SWSH', 'SVP', 'OBF', 'PAR' (or null)\",\n  \"hp\": \"HP number as integer (e.g., 220, 60, or null)\",\n  \"stage\": \"Basic / Stage 1 / Stage 2 / V / VMAX / VSTAR / ex / null\",\n  \"rarity\": \"Common / Uncommon / Rare / Double Rare / Ultra Rare / Special Illustration Rare / Secret Rare / Promo / null\",\n  \"attacks\": [\"Attack/Ability Name 1\", \"Attack/Ability Name 2\"],\n  \"confidenceScore\": 0.0 to 1.0,\n  \"hasFoilGlare\": true/false,\n  \"notes\": \"Brief observation on distinctive features, e.g. 'Full Art Shiny Charizard ex from Paldean Fates SV054/091'\"\n}\n";

const MODEL = 'claude-haiku-5-5';
const MAX_IMAGE_B64_CHARS = 1_500_000; // ~1.1 MB JPEG
const MAX_BODY_BYTES = MAX_IMAGE_B64_CHARS + 1_000;

const json = (obj, status = 200) =>
  new Response(JSON.stringify(obj), { status, headers: { 'content-type': 'application/json' } });

// Constant-time string compare.
function safeEqual(a, b) {
  const enc = new TextEncoder();
  const x = enc.encode(a), y = enc.encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

export default {
  async fetch(request, env) {
    if (request.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);

    if (!env.APP_TOKEN || !safeEqual(request.headers.get('x-app-token') ?? '', env.APP_TOKEN)) {
      return json({ error: 'unauthorized' }, 401);
    }

    // Per-IP rate limit (Cloudflare Rate Limiting binding, see wrangler.toml).
    if (env.LIMITER) {
      const ip = request.headers.get('cf-connecting-ip') ?? 'unknown';
      const { success } = await env.LIMITER.limit({ key: ip });
      if (!success) return json({ error: 'rate_limited' }, 429);
    }

    if (Number(request.headers.get('content-length') ?? 0) > MAX_BODY_BYTES) {
      return json({ error: 'too_large' }, 413);
    }

    let image;
    try {
      image = (await request.json())?.image;
    } catch {
      return json({ error: 'bad_json' }, 400);
    }
    if (
      typeof image !== 'string' ||
      image.length < 100 ||
      image.length > MAX_IMAGE_B64_CHARS ||
      !/^[A-Za-z0-9+/=]+$/.test(image) ||
      !image.startsWith('/9j/') // JPEG magic bytes in base64
    ) {
      return json({ error: 'bad_image' }, 400);
    }

    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 20_000);
    try {
      const upstream = await fetch('https://api.anthropic.com/v1/messages', {
        method: 'POST',
        signal: ctrl.signal,
        headers: {
          'x-api-key': env.ANTHROPIC_API_KEY,
          'anthropic-version': '2023-06-01',
          'content-type': 'application/json',
        },
        body: JSON.stringify({
          model: MODEL,
          max_tokens: 512,
          messages: [{
            role: 'user',
            content: [
              { type: 'image', source: { type: 'base64', media_type: 'image/jpeg', data: image } },
              { type: 'text', text: PROMPT },
            ],
          }],
        }),
      });
      if (!upstream.ok) return json({ error: 'upstream_error' }, 502); // never leak upstream details
      return new Response(upstream.body, { status: 200, headers: { 'content-type': 'application/json' } });
    } catch {
      return json({ error: 'upstream_unavailable' }, 502);
    } finally {
      clearTimeout(timer);
    }
  },
};
