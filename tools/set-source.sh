#!/bin/bash
# Switch neTV to new IPTV (Xtream Codes) credentials on this Mac.
#
# Usage:
#   ~/netv/tools/set-source.sh URL USERNAME PASSWORD [NAME]
#
# Replaces the URL and logins of the existing Xtream source (same source, so downloads and
# settings stay attached to it), checks them with the provider first, clears the category
# filters (category ids change with the provider; the TV guide gets the French ones), drops the old catalog and restarts neTV,
# which then loads the new catalog (about a minute).
# The credentials stay in .cache/server_settings.json on this Mac, never in git.
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
if [ $# -lt 3 ]; then
    echo "Usage: $0 URL USERNAME PASSWORD [NAME]"
    exit 1
fi
cd "$APP_DIR"

.venv/bin/python - "$@" <<'PY'
import json
import re
import sys
import urllib.parse
import urllib.request

from cache import CACHE_DIR, USERS_DIR, load_server_settings, save_server_settings

url, user, password = sys.argv[1].rstrip("/"), sys.argv[2], sys.argv[3]
name = sys.argv[4] if len(sys.argv) > 4 else ""
if not url.startswith("http"):
    url = "http://" + url

query = urllib.parse.urlencode({"username": user, "password": password})
req = urllib.request.Request(f"{url}/player_api.php?{query}", headers={"User-Agent": "TiviMate/4.7.0"})
try:
    with urllib.request.urlopen(req, timeout=20) as resp:  # noqa: S310 (provider given by the user)
        info = json.loads(resp.read()).get("user_info") or {}
except Exception as exc:
    sys.exit(f"Le fournisseur ne répond pas ou refuse ces identifiants ({exc}) : rien n'a été changé.")
if str(info.get("auth")) != "1":
    sys.exit("Le fournisseur refuse ces identifiants : rien n'a été changé.")

settings = load_server_settings()
sources = [s for s in settings.get("sources", []) if s.get("type") == "xtream"]
if not sources:
    sys.exit("Aucune source Xtream à remplacer : ajoute-la dans Réglages.")
src = sources[0]
src.update(url=url, username=user, password=password,
           epg_url=f"{url}/xmltv.php?{query}")
if name:
    src["name"] = name
save_server_settings(settings)

# Category ids change with the provider: films and series show everything again, and the
# TV guide (which shows only the chosen categories) gets the provider's French ones.
live = json.loads(urllib.request.urlopen(  # noqa: S310
    urllib.request.Request(f"{url}/player_api.php?{query}&action=get_live_categories",
                           headers={"User-Agent": "TiviMate/4.7.0"}), timeout=30).read())
french = [str(c["category_id"]) for c in live or []
          if re.match(r"^\s*\|?\s*FR\s*[|:I]", str(c.get("category_name") or ""))]
for path in USERS_DIR.glob("*/settings.json"):
    data = json.loads(path.read_text())
    data["vod_filter"] = []
    data["series_filter"] = []
    data["guide_filter"] = french
    data.pop("guide_selected_cats", None)
    path.write_text(json.dumps(data, indent=2))

for stale in ("vod_data.json", "series_data.json", "live_data.json", "genres.json"):
    (CACHE_DIR / stale).unlink(missing_ok=True)
print(f"Source « {src['name']} » : {url} (abonnement {info.get('status')}, "
      f"{info.get('max_connections')} connexion(s)), {len(french)} catégories TV françaises dans le guide")
PY

launchctl kickstart -k "gui/$(id -u)/com.augustin.netv"
echo "neTV redémarre et charge le nouveau catalogue (environ 1 minute)."
