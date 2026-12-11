#!/usr/bin/env bash
set -uo pipefail

DATA="/GNSSSYSUdata"
OFFICIAL="$DATA/official"
COMPARABLE="$DATA/comparable"
COMPOSE_DIR="/home/ponareaysr/mrtklib-docker-ui"
CSV_READER="/mnt/e/Master Degree/Term 1/Satelilite Navigation and Positioning Technology/ProjectGNSS/mrtklib/read_gnss_log.py"
STATE="$DATA/.auto-convert"
CHECK_INTERVAL=10
STABLE_CHECKS=12                  # 12 x 10 s = 120 s without growth
ROOTS=("$OFFICIAL" "$COMPARABLE")

mkdir -p "$STATE"
mkdir -p "$OFFICIAL/rtlog" "$OFFICIAL/rinex" "$OFFICIAL/solutions" "$OFFICIAL/csv"
mkdir -p "$COMPARABLE/rtlog" "$COMPARABLE/rinex" "$COMPARABLE/solutions" "$COMPARABLE/csv"
cd "$COMPOSE_DIR" || exit 1

convert_file() {
    local file="$1"
    local root="$2"
    local rel="$3"
    local stem="$4"
    local ext="$5"
    local root_name
    root_name="$(basename "$root")"

    if [ "$ext" = "ubx" ]; then
        # Receiver UBX -> RINEX observation + navigation
        docker compose exec -T mrtklib-web-ui \
            mrtk convert -r ubx -ti 1 -hm ZEDF9P \
            -o "/workspace/$root_name/rinex/$stem.obs" \
            -n "/workspace/$root_name/rinex/$stem.nav" \
            "/workspace/$root_name/$rel" || return 1

        # RINEX -> single-point position solution
        docker compose exec -T mrtklib-web-ui \
            mrtk post -p 0 \
            "/workspace/$root_name/rinex/$stem.obs" \
            -n "/workspace/$root_name/rinex/$stem.nav" \
            -o "/workspace/$root_name/solutions/$stem.pos" || return 1

        # Raw UBX -> receiver-position CSV
        python3 "$CSV_READER" "$file" \
            --csv "$root/csv/$stem.csv" || return 1

    elif [ "$ext" = "rtcm3" ]; then
        # NTRIP/base RTCM3 -> base RINEX only; no rover CSV or POS
        docker compose exec -T mrtklib-web-ui \
            mrtk convert -r rtcm3 -ti 1 -hm NTRIPBASE \
            -o "/workspace/$root_name/rinex/$stem.obs" \
            -n "/workspace/$root_name/rinex/$stem.nav" \
            "/workspace/$root_name/$rel" || return 1
    else
        return 1
    fi
}

process_file() {
    local file="$1"
    local root="$2"
    local rel stem ext root_name key
    local done_file size_file count_file size done_size previous_size stable_count
    local obs nav pos csv latest_size

    rel="${file#$root/}"
    stem="${rel#rtlog/}"
    ext="${stem##*.}"
    stem="${stem%.*}"
    root_name="$(basename "$root")"

    key="$(printf '%s' "$root_name/$rel" | sha256sum | cut -d' ' -f1)"
    done_file="$STATE/$key.done"
    size_file="$STATE/$key.size"
    count_file="$STATE/$key.count"

    size="$(stat -c %s "$file" 2>/dev/null || echo 0)"
    [ "$size" -gt 0 ] || return 0

    # New markers store the converted size, so later growth triggers reconversion.
    if [ -f "$done_file" ]; then
        done_size="$(cat "$done_file" 2>/dev/null || true)"
        if [ -z "$done_size" ] || [ "$done_size" = "$size" ]; then
            return 0
        fi
        echo "[$(date)] Recording grew after conversion; will reconvert: $file"
        rm -f "$done_file"
    fi

    previous_size="$(cat "$size_file" 2>/dev/null || echo -1)"

    # Size changed: recording is still active, restart the stable timer.
    if [ "$previous_size" != "$size" ]; then
        printf '%s' "$size" > "$size_file"
        printf '0' > "$count_file"
        return 0
    fi

    stable_count="$(cat "$count_file" 2>/dev/null || echo 0)"
    stable_count=$((stable_count + 1))
    printf '%s' "$stable_count" > "$count_file"
    [ "$stable_count" -lt "$STABLE_CHECKS" ] && return 0

    obs="$root/rinex/$stem.obs"
    nav="$root/rinex/$stem.nav"
    pos="$root/solutions/$stem.pos"
    csv="$root/csv/$stem.csv"

    mkdir -p "$(dirname "$obs")" "$(dirname "$pos")" "$(dirname "$csv")"

    echo "[$(date)] Converting $root_name $ext after 120 seconds without growth: $file"

    if convert_file "$file" "$root" "$rel" "$stem" "$ext"; then
        latest_size="$(stat -c %s "$file" 2>/dev/null || echo 0)"

        # Never mark a file finished if it grew during conversion.
        if [ "$latest_size" != "$size" ]; then
            echo "[$(date)] File grew during conversion; will reconvert later."
            printf '%s' "$latest_size" > "$size_file"
            printf '0' > "$count_file"
            return 0
        fi

        printf '%s' "$size" > "$done_file"
        rm -f "$size_file" "$count_file"
        echo "[$(date)] Finished:"
        echo "  $obs"
        echo "  $nav"

        if [ "$ext" = "ubx" ]; then
            echo "  $pos"
            echo "  $csv"
            if [ ! -s "$pos" ]; then
                echo "WARNING: POS is empty; MRTKLIB found no valid computed epochs (Q=0). CSV may still contain receiver positions."
            fi
        fi

        if [ ! -s "$obs" ]; then
            echo "WARNING: OBS is empty; the input may not contain convertible observations."
        fi
        if [ ! -s "$nav" ]; then
            echo "WARNING: NAV is empty; the input may not contain navigation messages."
        fi
    else
        echo "[$(date)] Conversion failed; will retry."
    fi
}

echo "Watching:"
echo "  $OFFICIAL/rtlog     (Stream 1: UBX -> OBS/NAV/POS/CSV)"
echo "  $COMPARABLE/rtlog   (Stream 2: RTCM3 -> base OBS/NAV)"
echo "Conversion starts after 120 seconds without growth."

while true; do
    for root in "${ROOTS[@]}"; do
        while IFS= read -r -d '' file; do
            process_file "$file" "$root"
        done < <(find "$root/rtlog" -type f \( -name '*.ubx' -o -name '*.rtcm3' \) -print0)
    done

    sleep "$CHECK_INTERVAL"
done
