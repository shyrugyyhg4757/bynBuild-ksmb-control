#!/usr/bin/env bash
cd "$(dirname "$0")"
exec 9>.lock
flock -n 9 || exit 0

API="https://api.github.com/repos/$GITHUB_REPOSITORY/contents"
AUTH="Authorization: Bearer $GITHUB_TOKEN"
UA="User-Agent: ksmb-control/1.0"

publish() {
  local sha body
  sha=$(curl -s -H "$AUTH" -H "$UA" "$API/status.txt" | jq -r '.sha // empty')
  body=$(jq -n --arg c "$(printf '%s' "$1" | base64 -w0)" --arg s "$sha" \
    '{message:"status",content:$c} + (if $s=="" then {} else {sha:$s} end)')
  curl -s -o /dev/null -X PUT -H "$AUTH" -H "$UA" "$API/status.txt" -d "$body"
}
get() { curl -fsSL -H "$UA" -o "$2.tmp" "$1" && mv "$2.tmp" "$2" || { rm -f "$2.tmp"; echo "FAILED: $2"; return 1; }; }

# files-begin: file manager used by the app
publish_file() {
  local sha
  sha=$(curl -s -H "$AUTH" -H "$UA" "$API/$1" | jq -r '.sha // empty')
  base64 -w0 "$2" > .upload.b64
  jq -n --rawfile c .upload.b64 --arg s "$sha" \
    '{message:"files",content:$c} + (if $s=="" then {} else {sha:$s} end)' > .upload.json
  curl -s -o /dev/null -X PUT -H "$AUTH" -H "$UA" "$API/$1" -d @.upload.json
}
reply() { # id ok message
  jq -n --arg id "$1" --argjson ok "$2" --arg m "$3" '{id:$id,ok:$ok,error:$m}' > .reply.json
  publish_file reply.json .reply.json
}
files_step() {
  local req id op root full rel
  req=$(raw request.txt) || return 0
  id=$(jq -r '.id // empty' <<<"$req" 2>/dev/null)
  { [ -z "$id" ] || [ "$id" = "$LASTREQ" ]; } && return 0
  LASTREQ="$id"
  op=$(jq -r '.op' <<<"$req")
  root=$(pwd -P)
  full=$(realpath -m -- "./$(jq -r '.path // ""' <<<"$req")")
  [[ "$full" == "$root" || "$full" == "$root"/* ]] || { reply "$id" false "مسار غير مسموح"; return 0; }
  rel="${full#"$root"}"; rel="${rel#/}"
  shopt -s nocasematch
  case "$rel" in
    plugins/playit*|run.sh|run.new|.devcontainer*|.git|.git/*|.upload*|.reply*)
      shopt -u nocasematch; reply "$id" false "هذا الملف محمي"; return 0;;
  esac
  shopt -u nocasematch
  case "$op" in
    ls)
      [ -d "$full" ] || { reply "$id" false "المجلد غير موجود"; return 0; }
      find "$full" -mindepth 1 -maxdepth 1 ! -name '.reply*' ! -name '.upload*' -printf '%y\t%f\n' | sort -k1,1 -k2 | head -n 300 \
        | jq -R -s --arg id "$id" '{id:$id,ok:true,items:[split("\n")[]|select(length>0)|split("\t")|{d:(.[0]=="d"),n:.[1]}]}' > .reply.json
      publish_file reply.json .reply.json;;
    get)
      [ -f "$full" ] || { reply "$id" false "الملف غير موجود"; return 0; }
      [ "$(stat -c %s "$full")" -le 200000 ] || { reply "$id" false "الملف كبير، ما بينفتح"; return 0; }
      { [ ! -s "$full" ] || grep -qI . "$full"; } || { reply "$id" false "هذا مو ملف نصي"; return 0; }
      jq -n --arg id "$id" --rawfile t "$full" '{id:$id,ok:true,content:$t}' > .reply.json
      publish_file reply.json .reply.json;;
    put)
      [ -d "$full" ] && { reply "$id" false "هذا مجلد"; return 0; }
      mkdir -p "$(dirname "$full")"
      [ -f "$full" ] && cp "$full" "$full.bak"
      jq -j '.content // ""' <<<"$req" > "$full" && reply "$id" true "" || reply "$id" false "ما انحفظ";;
    del)
      [ -f "$full" ] && rm -f "$full" && reply "$id" true "" || reply "$id" false "ما انحذف";;
    *) reply "$id" false "طلب غير معروف";;
  esac
}
# files-end
command -v jq >/dev/null || { sudo apt-get update; sudo apt-get install -y jq curl; }
raw() { curl -sf -H "$AUTH" -H "$UA" -H "Accept: application/vnd.github.raw+json" "$API/$1"; }
if [ -z "$UPDATED" ] && raw run.sh > run.new && [ -s run.new ] && bash -n run.new && ! cmp -s run.new run.sh; then
  mv run.new run.sh
  UPDATED=1 exec bash run.sh
fi
publish "جاري تجهيز السيرفر..."
mkdir -p plugins
# keep the icon and settings from the earlier project zip, if present
[ -f 10-purpur-server.zip ] && unzip -n 10-purpur-server.zip server-icon.png server.properties eula.txt 'plugins/voicechat/*'

if [ ! -f purpur.jar ]; then
  VER=$(curl -sf -H "$UA" https://api.purpurmc.org/v2/purpur | jq -r '.versions[-1]')
  get "https://api.purpurmc.org/v2/purpur/$VER/latest/download" purpur.jar || { publish "فشل تنزيل Purpur"; exit 1; }
fi

GEY=https://download.geysermc.org/v2/projects
[ -f plugins/Geyser-Spigot.jar ] || get "$GEY/geyser/versions/latest/builds/latest/downloads/spigot" plugins/Geyser-Spigot.jar
[ -f plugins/Floodgate-Spigot.jar ] || get "$GEY/floodgate/versions/latest/builds/latest/downloads/spigot" plugins/Floodgate-Spigot.jar
if [ ! -f plugins/playit.jar ]; then
  URL=$(curl -sf -H "$UA" https://api.github.com/repos/playit-cloud/playit-minecraft-plugin/releases/latest \
    | jq -r '[.assets[] | select(.name|endswith(".jar"))][0].browser_download_url // empty')
  [ -n "$URL" ] && get "$URL" plugins/playit.jar
fi

# Plugins chosen in the app (re-read on every start)
if curl -sf -H "$AUTH" -H "$UA" -H "Accept: application/vnd.github.raw+json" "$API/plugins.txt" -o plugins.new; then
  mv plugins.new plugins.txt
fi
KEEP=" "
FAILED=""
while IFS= read -r p || [ -n "$p" ]; do
  p=$(echo "$p" | tr -d '\r ')
  [ -z "$p" ] && continue
  if [[ "$p" == https://* ]]; then
    f="plugins/app-url-$(echo -n "$p" | md5sum | cut -c1-8).jar"
    url="$p"
  else
    f="plugins/app-$p.jar"
    url=""
  fi
  KEEP="$KEEP$f "
  [ -f "$f" ] && continue
  [ -z "$url" ] && url=$(curl -sf -H "$UA" -G "https://api.modrinth.com/v2/project/$p/version" \
    --data-urlencode 'loaders=["purpur","paper","spigot","bukkit"]' \
    | jq -r --arg p "$p" '(if $p=="authmereloaded" then [.[].files[] | select(.filename|endswith("Paper.jar"))][0] else null end)
        // (.[0].files | (map(select(.primary))[0] // .[0])) | .url // empty')
  { [ -n "$url" ] && get "$url" "$f"; } || FAILED="$FAILED $p"
done < plugins.txt
for f in plugins/app-*.jar; do
  [ -e "$f" ] && [[ "$KEEP" != *" $f "* ]] && rm -f "$f"
done

[ -f plugins/voicechat/voicechat-server.properties ] || { mkdir -p plugins/voicechat; echo "port=25565" > plugins/voicechat/voicechat-server.properties; }
[ -f eula.txt ] || echo "eula=true" > eula.txt
[ -f server.properties ] || cat > server.properties <<'PROPS'
motd=\u00a7b\u00a7lKSMB \u00a77(Java + Bedrock + Voice)
online-mode=false
server-port=25565
max-players=500
difficulty=normal
gamemode=survival
pvp=true
spawn-protection=0
view-distance=10
simulation-distance=8
allow-flight=false
enable-command-block=true
white-list=false
PROPS
[ -f server-icon.png ] || echo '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' | base64 -d > server-icon.png
[ -f plugins/Geyser-Spigot/config.yml ] && sed -i 's/auth-type: online/auth-type: floodgate/' plugins/Geyser-Spigot/config.yml

TOTAL=$(awk '/MemTotal/ {print int($2/1048576)}' /proc/meminfo)
HEAP=$((TOTAL - 3)); [ $HEAP -gt 12 ] && HEAP=12; [ $HEAP -lt 2 ] && HEAP=2
rm -f console; mkfifo console; exec 3<>console
LASTCMD=$(raw commands.txt)
LASTREQ=$(raw request.txt | jq -r '.id // empty' 2>/dev/null)
OUT=""
java -Xms${HEAP}G -Xmx${HEAP}G -XX:+UseG1GC -jar purpur.jar --nogui > server.log 2>&1 <&3 &
PID=$!

LAST=""
while kill -0 $PID 2>/dev/null; do
  S="السيرفر يقلع..."
  grep -q 'Done (' server.log && S="السيرفر شغال"
  LINK=$(grep -oE 'https://playit\.gg/claim/[A-Za-z0-9]+' server.log | tail -n1)
  [ -n "$LINK" ] && S="$S"$'\n'"$LINK"
  [ -n "$FAILED" ] && S="$S"$'\n'"إضافات ما انزلت:$FAILED"
  # command sent from the app: "id|command"
  CMD=$(raw commands.txt)
  if [ -n "$CMD" ] && [ "$CMD" != "$LASTCMD" ]; then
    LASTCMD="$CMD"
    C="${CMD#*|}"
    N=$(wc -l < server.log)
    printf '%s\n' "${C#/}" >&3
    sleep 4
    OUT="> $C"$'\n'"$(tail -n +$((N + 1)) server.log | tail -n 12 | cut -c1-200)"
  fi
  [ -n "$OUT" ] && S="$S"$'\n'"$OUT"
  [ "$S" != "$LAST" ] && publish "$S" && LAST="$S"
  files_step; sleep 5; files_step; sleep 5
done
publish "السيرفر توقف:"$'\n'"$(grep -E ' (ERROR|WARN)\]' server.log | head -n 25 | cut -c1-200)"
# keep the files tab working after the server stops (e.g. to fix a broken config)
while :; do files_step; sleep 5; done
