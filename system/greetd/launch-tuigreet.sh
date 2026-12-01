#!/usr/bin/env bash
# Launch minimalist tuigreet with clock positioned directly above the form box,
# concurrent fingerprint wake support, and Linux VT palette synced from Wallust

PALETTE_FILE="/etc/greetd/tuigreet-palette"

if [ "${TERM:-}" = "linux" ] && [ -r "$PALETTE_FILE" ]; then
    while IFS='=' read -r key raw_val; do
        val="${raw_val//\"/}"
        case "$key" in
            P[0-9A-F])
                if [[ "$val" =~ ^[0-9A-Fa-f]{6}$ ]]; then
                    idx="${key#P}"
                    printf '\033]P%s%s' "$idx" "$val"
                fi
                ;;
        esac
    done < "$PALETTE_FILE"
    printf '\033[?25l\033[2J\033[H'
fi

exec /usr/local/bin/tuigreet-wrap tuigreet --config /etc/greetd/tuigreet.toml "$@"
