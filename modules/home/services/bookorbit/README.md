# BookOrbit

Self-hosted reading platform (epub/pdf/cbz/audiobooks, Kobo + KOReader sync).
Upstream: <https://github.com/bookorbit/bookorbit>, docs at
<https://bookorbit.app>.

The containers come from the nix-podman-stacks `bookorbit` stack. This wrapper
adds sops secrets, the subdomain, and a set of overrides that keep the
deployment exactly as it was under the local stack dafos ran before nps shipped
one (removed 2026-10-04).

## Overrides on top of nps, and why

| Override                                                                                             | Why                                                                                                                                                    |
| ---------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `bookorbit-db` mounts `~/stacks/bookorbit/db` at `/var/lib/postgresql/data`, `PGDATA=…/pgdata`       | The cluster predates the nps stack, which mounts `~/stacks/bookorbit/postgres` at `/var/lib/postgresql`. Dropping this starts an empty database.       |
| `volumeMap.books` forced to `/mnt/bookorbit:/libraries`, plus `/audiobooks`, `LIBRARY_BROWSE_ROOT=/` | Library paths are stored in the database by container path; nps mounts a single tree at `/books`.                                                      |
| `EMAIL_` / `MIGRATION_` / `BOOK_REQUEST_ENCRYPTION_KEY`                                              | Encrypt credentials BookOrbit stores in its database. Removing one leaves what is stored unreadable.                                                   |
| `OIDC_ALLOW_LOCAL_ISSUERS=true`                                                                      | Authelia resolves to a LAN address from inside the container, which BookOrbit refuses by default.                                                      |
| OIDC client forced `public`, no secret; `offline_access` + refresh tokens; `groups` in the id_token  | The provider in BookOrbit's UI is configured as a public PKCE client. nps registers a confidential one, so `clientSecretHash` is an empty placeholder. |
| Book dock, `TRUST_PROXY`, read-only rootfs, `autoUpdate = "local"` on the db                         | Kept from the local stack.                                                                                                                             |

nps also creates an empty `bookorbit_admin` LLDAP group and registers the
`bookorbit://oauth2-callback` redirect for the mobile app; neither is used yet.

## One-time setup

Two steps happen in the web UI; neither can be expressed in Nix.

### 1. The setup wizard

The first admin account is created through `/auth/setup`, guarded by the
`SETUP_BOOTSTRAP_TOKEN` header. Read the token with:

```bash
ssh dafoltop -- sops -d ~/.config/dafos/secrets/dafoltop/bookorbit.yaml
```

### 2. OIDC / SSO

BookOrbit stores its OIDC providers in the database, not in the environment, so
the Authelia side is declared here but the app side is filled in by hand under
**Settings → Admin → OIDC / SSO → Add Provider**:

| Field         | Value                                    |
| ------------- | ---------------------------------------- |
| Slug          | `authelia`                               |
| Issuer URI    | `https://auth.daftdaf.dev`               |
| Client ID     | `bookorbit`                              |
| Client secret | _(empty — this is a public PKCE client)_ |
| Scopes        | `openid profile email groups`            |

Access is gated on the `bookorbit_user` LLDAP group by an Authelia authorization
policy, because BookOrbit itself will happily auto-provision any user the IdP
hands it.

Group mappings (BookOrbit permissions ← `groups` claim) are re-synced on every
login; the "permissions for auto-provisioned users" list is applied once, at
account creation.

`DISABLE_LOCAL_AUTH` stays `false`. Only once an administrator account is linked
to the provider is it safe to flip it; BookOrbit refuses to start if that would
lock everyone out, and flipping it back is the recovery path when Authelia is
down.

## Kobo and KOReader

Traefik puts no Authelia forward-auth in front of BookOrbit (it does its own
OIDC), so device endpoints authenticate with BookOrbit's own tokens and need no
bypass: a bad token gets a 401 JSON from BookOrbit, not an Authelia redirect.

- **Kobo native sync:** Settings → Kobo → add a device; it shows
  `https://book.daftdaf.dev/api/v1/kobo/<token>`, which goes in
  `[OneStoreServices] api_endpoint` of `.kobo/Kobo/Kobo eReader.conf`. The token
  is the only credential and lives in that URL.
- **KOReader:** BookOrbit ships its own `bookorbit.koplugin` (catalogue,
  progress, two-way highlights, reading stats), which replaces the stock
  _Progress sync_ (kosync) plugin and OPDS. Settings → KOReader → create sync
  credentials → _Download preconfigured plugin_; unzip into `koreader/plugins/`.
  Leave kosync unconfigured to avoid double syncing. OPDS (`/api/v1/opds`, Basic
  auth with OPDS users) exists for other readers.

Cédric's Kobo Libra Colour (firmware 4.46) launches KOReader from NickelMenu
(`.adds/nm/koreader`). **NickelMenu does not support Kobo firmware 5.x**
(pgaskin/NickelMenu#230), so firmware updates are declined and
`AcceptPreviewUpgrades=false` is set; KOReader on 5.x would also need the
`kobov5` package instead of `kobo`.

## Metadata normalizer

`bookorbit-normalizer` (user timer, hourly, `normalizer.enable`) keeps genres,
tags and languages on the library's own list in
[normalizer-rules.json](normalizer-rules.json): 11 genres (max 3), a fixed tag
list, aliases (`SF` → `Science-fiction`, `fr` → `Français`), and names to drop.

- It only looks at books whose genres or language are not canonical, maps what
  the alias table knows, and asks a local LLM (Ollama: gemma4 on dafbox, else
  qwen2.5:7b on dafoltop) for the rest. Then it locks `genres` and `tags` and
  rewrites the epub. Empty non-canonical genres and tags are deleted.
- Series and titles, once per book (`series-checked.json` in its state dir): a
  book without a series gets the one BookOrbit's providers find (a preview,
  nothing else is applied), matched by the LLM to the author's series already in
  the library, translated names included ("Wolf Den Trilogy" → "L'Antre des
  louves"); an unmatched name is kept and alerted. Titles carrying "tome N" or
  the series name are cleaned by the LLM, which may only reuse words of the
  title, subtitle and series. Title, subtitle and series are then locked. Delete
  the book's id from the state file to check it again.
- Theme tags, once per fiction book (`themes-checked.json`): the GPU model picks
  up to 4 from `themes` (creatures, magic systems, worlds, settings, sub-genres;
  `themeHints` define the ambiguous ones), then confirms each one with a closed
  question. Themes in `themeGenres` need that genre on the book. Tags are only
  ever added. With dafbox off the pass waits: the CPU model guesses themes
  badly. A new theme only reaches existing books after their ids are removed
  from the state file.
- The theme pass also reads the readers' genres and shelves Hardcover and
  Goodreads give for the book (`/metadata-fetch/lookup`; BookOrbit's genre
  `maxCount` is unset so all of them come back). One the alias table maps to a
  theme is taken as is; the rest are hints for the model. Editing `themes`,
  `themeHints` or `themeGenres` re-runs the pass over the whole library (the
  state file stores a hash of them). The first pass takes ~20 s a book.
- Page counts the books lack are computed from their own file: epub/kepub text
  at `charsPerPage` (1750, the median over 18 books with a known count, ±20 %
  between editions), a cbz's image count. Existing counts are kept.
- A book with locked, empty genres is left alone: no genre is a choice
  (contemporary literary fiction).
- No LLM reachable: the book waits for the next run. A book the LLM leaves
  without a genre raises one Home Assistant alert.
- To teach it a name, add it to `aliases` or `drop`; to change the taxonomy,
  edit `genres` / `tags` (rename existing ones in BookOrbit too).
- Try it without writing: `systemctl --user cat bookorbit-normalizer` for the
  environment, then run the same command with `--dry-run`.
  `python3 normalizer.py --self-test` checks the alias logic.

It needs an API key (BookOrbit → Settings → API keys, an editor account, no
expiry) stored as `normalizer-api-key` in `secrets/dafoltop/bookorbit.yaml`:
sops-nix checks the key exists at build time, so dafoltop does not build without
it.

## Notes

- The database image must ship `pgvector`; a stock `postgres` image is missing
  the `vector` extension the migrations need (`uuid-ossp` and `pg_trgm` too).
- `/mnt/bookorbit/{books,livres}` is a **copy** of
  `/mnt/grimmory/{books,livres}` taken on 2026-09-06. Both apps write to their
  libraries — metadata write-back, kepubify conversions, file renaming — so
  sharing one tree has them undoing each other's work. The two copies drift.
  Audiobooks are shared (`/mnt/data/Audio/Audiobooks`), since nothing here
  writes to them: the "Livres audio" library (id 3, created 2026-12-09 on
  `/audiobooks`) has file write and file rename **off** so grimmory's view stays
  valid. It is `book_per_folder`, so a folder of chapter mp3s is one book. It is
  backed up through dafoltop's `backup.extraPaths`.
- The upload / Book Dock size limit is the admin setting `max_upload_size_mb`
  (Settings → Admin, or `PATCH /api/v1/app-settings/max_upload_size_mb`), stored
  in the database. Older installs were seeded at 500; it was raised to 4096 on
  2026-12-09, the app's hard maximum. Uploads go in 16 MB chunks, so Traefik
  sees no large body or long request.
- Both libraries are `book_per_folder`: all files in one folder form a single
  book, whatever their names (the upstream docs claim otherwise; the scanner
  does not). The mode cannot be changed after creation. The Grimmory copy had
  flat series folders, which merged 27 books into 11 until they were split on
  2026-10-08.
- **Never `mv` a file out of a multi-file book folder.** The watcher matches the
  inode and moves the _whole book_ to the new folder, then drops the files left
  behind, along with their per-file reading progress. To split a book, copy the
  file to a staging directory outside the library folders, `mv` the copy into
  its own folder (a new inode becomes a new book), then delete the original
  (only its file row goes).
- Both containers carry `wants = [ "sops-nix.service" ]`. On a _first_ start,
  `create-extra-files` can otherwise read the secrets before sops-nix has
  written them; postgres then aborts initdb with "superuser password is not
  specified". This bit on the initial dafoltop deploy.
