#!/usr/bin/env bash
# Instala y arranca el monitor de impresión de Bambu Lab para el widget de la barra.
set -euo pipefail

plugin_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
service_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
unit="$service_dir/bambu-print-monitor.service"

mkdir -p "$service_dir"
cp -f "$plugin_dir/bambu-print-monitor.service" "$unit"
systemctl --user daemon-reload
systemctl --user enable --now bambu-print-monitor.service

echo "Monitor activo:"
systemctl --user --no-pager status bambu-print-monitor.service | head -8 || true
