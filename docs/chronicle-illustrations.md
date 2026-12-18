# Chronicle illustrations

Pictures for the heaviest moments of a chronicle, generated with Cloudflare
Workers AI. Design only; nothing here is built yet.

## Starting point

- `ChronicleSpine` already picks the moments worth telling; each entry
  carries `weight` and `era`.
- `ChronicleGame` makes one LLM call and saves a `Chronicle` row plus a file
  in `reports/`.
- `render_markdown` escapes HTML (`escape_html: true`), so an HTML comment in
  the chronicle shows up as text.
- Active Storage is off (`config/application.rb` comments out the engine) and
  there is no `config/storage.yml`.
- No HTTP gem beyond what `ruby_llm` pulls in; `Net::HTTP` is enough.

## Flow

1. `civ chronicle GAME_ID` writes the chronicle as today. The prompt now also
   asks for an illustration marker after the passages of the heaviest entries.
2. `civ illustrate CHRONICLE_ID` reads the markers, calls Workers AI once per
   marker and saves the images.
3. `chronicles#show` replaces each marker with its image, or drops it when
   the image does not exist.

Illustrating is a separate step, so a Cloudflare failure never costs the
chronicle and images can be regenerated without paying for the text again.

## Marker

One line on its own, after the passage it illustrates:

```
[[illustration era=ERA_MEDIEVAL: archers on the walls of a burning city at dusk, siege towers in the smoke]]
```

- Scene always in English, whatever the chronicle language.
- `era` copied from the entry, so the code picks the style.
- No text, banners, maps or civilization names in the scene; describe
  armour, buildings, landscape instead.
- At most 4 markers, only for the entries with the highest `weight`.
- Double square brackets survive `escape_html`, and Redcarpet leaves them
  alone.

## Prompt change (`app/prompts/chronicle_game.md`)

- New section "Illustrations": when, how many, the marker format, the
  no-text rule.
- The rest of the chronicle prompt stays as is.

## Style per era

A fixed suffix appended to the scene in code, not chosen by the LLM.

| Era key | Style suffix |
|---|---|
| ERA_ANCIENT, ERA_CLASSICAL | ancient fresco, mosaic, muted earth pigments |
| ERA_MEDIEVAL | illuminated manuscript, gold leaf, flat perspective |
| ERA_RENAISSANCE | oil painting, chiaroscuro |
| ERA_INDUSTRIAL | engraving, lithograph, cross-hatching |
| ERA_MODERN, ERA_POSTMODERN, ERA_FUTURE | archival photograph, propaganda poster |

Keys come from the `era_entered` payload. The log never records
`ERA_ANCIENT`, because every civ starts there, so an entry before the first
era lead has `era: nil`. A missing era means the ancient style. An unknown
key falls back to the oil painting style.

## Components

| Piece | Responsibility |
|---|---|
| `ChronicleIllustrations` (PORO) | parse markers from `content`: index, era, scene; build the full prompt with the era style |
| `ImageClient` | thin adapter over the Workers AI REST call; returns image bytes |
| `IllustrateChronicle` (service) | for each marker: call `ImageClient`, write the file |
| `CivCli#illustrate` | `civ illustrate CHRONICLE_ID` |
| `ChroniclesController#illustration` | `send_file` one image |
| `chronicles/show` | swap markers for `![scene](url)` before `render_markdown` |

## Workers AI call

```
POST https://api.cloudflare.com/client/v4/accounts/{account_id}/ai/run/@cf/black-forest-labs/flux-1-schnell
Authorization: Bearer {token}
{"prompt": "...", "steps": 4}
→ {"result": {"image": "<base64 JPEG>"}}
```

- Credentials from `CLOUDFLARE_ACCOUNT_ID` and `CLOUDFLARE_API_TOKEN`.
- Model in a constant. FLUX.1 schnell first: `prompt` up to 2048 chars,
  `steps` up to 8 (default 4), answers JSON with a base64 JPEG.
- Price checked 2026-12-18: 4.8 neurons per 512x512 tile plus 9.6 per step,
  about 43 neurons per image. The free 10,000 neurons a day cover ~200
  images.
- Upgrade candidates if schnell looks too generic: `@cf/black-forest-labs/flux-2-dev`,
  `@cf/leonardo/lucid-origin`, `@cf/leonardo/phoenix-1.0`. All cost roughly
  10–15x more per image, still free for a few chronicles a day.
- SDXL variants are beta and answer with raw PNG; skip them.
- A failed call skips that marker and reports it; the others still run.

## Storage

- Files on disk: `storage/illustrations/<chronicle_id>/<index>.jpg`.
- No new table and no Active Storage; the marker index ties the file to its
  place in the text.
- Regenerating overwrites the files.

## Tests

- `ChronicleIllustrations`: parses a marker; ignores malformed lines; maps
  era to style; missing era gets the ancient style; unknown era falls back.
- `IllustrateChronicle`: one fake `ImageClient` call per marker; writes the
  files; one failure does not stop the rest.
- `ImageClient`: decodes base64 from a stubbed HTTP response; raises on a
  non-success answer.
- `CivCli`: `illustrate` with an unknown id prints usage.
- Controller/view: marker with an image renders `<img>`; marker without one
  renders nothing.

## Order of work

1. `ChronicleIllustrations` parsing and styles.
2. `ImageClient` against a stubbed HTTP response.
3. `IllustrateChronicle` with a fake client.
4. `civ illustrate` command.
5. Controller action and view swap.
6. Prompt section; run on one real game and look at the result.

## Open questions

- Is FLUX.1 schnell good enough for historical scenes, or is flux-2-dev or
  a Leonardo model worth it? Decide on one real chronicle.
- Do 4 images per chronicle feel right, or should it follow the number of
  heavy entries?
