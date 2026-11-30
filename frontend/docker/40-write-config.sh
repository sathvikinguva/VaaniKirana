#!/bin/sh
# Writes the PUBLIC runtime config consumed by Flutter Web (AppConfig.load).
# Only the Supabase URL and the publishable/anon key belong here — never the service-role key.
set -eu

json_escape() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'; }

cat > /usr/share/nginx/html/config.json <<EOF
{
  "supabaseUrl": "$(json_escape "${SUPABASE_URL:-}")",
  "supabaseAnonKey": "$(json_escape "${SUPABASE_ANON_KEY:-}")",
  "apiBaseUrl": "$(json_escape "${PUBLIC_API_BASE_URL:-}")"
}
EOF
echo "vaani: wrote config.json (supabase configured: $([ -n "${SUPABASE_URL:-}" ] && [ -n "${SUPABASE_ANON_KEY:-}" ] && echo yes || echo no))"
