# ---------------------------------------------------------------------------
# jq Helpers
# ---------------------------------------------------------------------------

# jq-find - Search JSON files recursively for a given jq expression that has a value.
#           The expression is matched at any depth in the document, so
#           `.branchPortalConfig.preferredTimezone` matches whether it lives at
#           root or nested under `config` or anywhere else.
# Usage:
#   jq-find <expression> [folder]
#   jq-find '.branchPortalConfig.preferredTimezone'          → searches current dir
#   jq-find '.branchPortalConfig.preferredTimezone' ./config → searches ./config
# Output: <value>:<file>:<line>
function jq-find() {
    local expr="$1"
    local folder="${2:-.}"

    [ -z "$expr" ] && { echo "Usage: jq-find <jq-expression> [folder]"; return 1 }
    [[ "$expr" != .* ]] && { echo "Error: expression must start with '.'"; return 1 }

    # Extract the first key from the expression (e.g. .branchPortalConfig.x → branchPortalConfig)
    # Use select(has("firstKey")) to find any object at any depth that has the key,
    # then drill into the full expression from there.
    # This avoids first() grabbing nulls from objects that don't have the key.
    local first_key
    first_key=$(echo "$expr" | grep -oE '^\.[^.]+' | sed 's/^\.//')

    local recursive_expr=".. | objects | select(has(\"${first_key}\")) | ${expr} // empty"

    # Last key in the expression — used to find the line number via grep
    local last_key
    last_key=$(echo "$expr" | grep -oE '[^.]+$')

    local f val line
    while IFS= read -r f; do
        val=$(jq -r "$recursive_expr" "$f" 2>/dev/null)
        if [ -n "$val" ] && [ "$val" != "null" ]; then
            line=$(grep -n "\"${last_key}\"" "$f" | head -1 | cut -d: -f1)
            echo "${val}:${f}:${line:-?}"
        fi
    done < <(find "$folder" -name "*.json")
}
