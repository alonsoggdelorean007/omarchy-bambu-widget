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

# Función para eliminar el plugin
remove_plugin() {
  echo "Eliminando plugin Bambu Print..."
  
  # Detener y deshabilitar el servicio
  systemctl --user stop bambu-print-monitor.service || true
  systemctl --user disable bambu-print-monitor.service || true
  
  # Eliminar el archivo de servicio
  rm -f "$unit"
  
  # Eliminar el widget de la barra
  omarchy bar remove io.github.omarchyuser.bambu-print || true
  
  # Eliminar el directorio del plugin
  local plugin_id="io.github.omarchyuser.bambu-print"
  local plugin_dir="$HOME/.config/omarchy/plugins/$plugin_id"
  if [ -d "$plugin_dir" ]; then
    rm -rf "$plugin_dir"
    echo "Plugin eliminado: $plugin_dir"
  fi
  
  # Eliminar el archivo de estado del monitor
  local cache_dir="$HOME/.cache"
  local status_file="$cache_dir/omarchy-bambu-print.json"
  if [ -f "$status_file" ]; then
    rm -f "$status_file"
    echo "Archivo de estado eliminado: $status_file"
  fi
  
  echo "¡Plugin Bambu Print eliminado!"
}

# Si se llama con --remove, elimina el plugin
if [[ "${1:-}" == "--remove" ]]; then
  remove_plugin
  exit 0
fi
