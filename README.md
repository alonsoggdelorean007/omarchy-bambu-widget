# Bambu Print · widget de progreso de impresión 3D para Omarchy

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

Widget para la **barra superior de Omarchy** que muestra en directo el progreso
de una impresión 3D enviada desde **Bambu Studio**: un **anillo verde redondo
con el porcentaje** y el **tiempo restante** al lado.

![Vista previa del widget en la barra](docs/preview.png)

## Características

- Anillo circular verde con el porcentaje de impresión en su interior.
- Tiempo restante estimado (`1h 17m`), estado (`Imprimiendo`, `En pausa`,
  `Finalizada`, `Error`, `Sin conexión`) y nombre del archivo.
- Tarjeta de detalles al hacer clic: capa actual/total, temperatura de boquilla
  y de base, nombre del proyecto y código de error si lo hubiera.
- Descubrimiento automático de la impresora a partir de la configuración de
  Bambu Studio y de la red local, sin configurar IP manualmente.
- Certificado TLS de la impresora verificado con la CA de Bambu Lab.
- Conexión **solo de lectura** al MQTT local de la impresora: únicamente pide
  el estado (`pushing.start` / `pushall`), nunca envía órdenes de impresión.
- Las credenciales nunca se guardan en el archivo de estado ni en los logs.
- Textos localizados (`en`, `es`), siguiendo el idioma de Omarchy.

## Requisitos

- Omarchy con el shell Quickshell en funcionamiento.
- Bambu Studio instalado (Flatpak o nativo) y una impresora Bambu Lab
  accesible en la misma red local.
- Python 3 (biblioteca estándar, sin dependencias externas).

## Instalación

```bash
git clone https://github.com/TU_USUARIO/omarchy-bambu-widget.git \
  ~/.config/omarchy/plugins/io.github.omarchyuser.bambu-print

~/.config/omarchy/plugins/io.github.omarchyuser.bambu-print/install.sh
omarchy bar put io.github.omarchyuser.bambu-print --section right
```

`install.sh` copia el servicio de usuario
`bambu-print-monitor.service`, lo habilita y lo arranca. A partir de ahí el
widget aparece en la barra en cuanto haya una impresión activa.

### Configuración opcional

Si la detección automática no encuentra la impresora (por ejemplo, si hay
varias en la red o usas una IP fija), crea `config.json` dentro de la carpeta
del plugin con los datos de la pantalla de la impresora
(*Ajustes → Red → Código de acceso*):

```json
{
  "printer_ip": "192.168.1.50",
  "device_id": "TU_NUMERO_DE_SERIE",
  "access_code": "12345678"
}
```

> `config.json` está excluido en `.gitignore`: no lo subas a GitHub, contiene
> el código de acceso de tu impresora.

## Eliminación

Para eliminar el plugin y el servicio:

```bash
~/.config/omarchy/plugins/io.github.omarchyuser.bambu-print/install.sh --remove
```

Esto detendrá el servicio, eliminará el widget de la barra y borrará todos los archivos asociados.

## Controles

| Acción | Qué hace |
| --- | --- |
| Clic izquierdo | Abre la tarjeta con los detalles de la impresión |
| Clic derecho | Reinicia el monitor y vuelve a conectar |
| Clic central | Abre Bambu Studio |

## Cómo funciona

1. `bambu_monitor.py` lee los códigos de acceso guardados por Bambu Studio y
   detecta la IP de la impresora (conexión activa de Bambu Studio o tabla ARP
   con el OUI de Bambu Lab).
2. Abre TLS al puerto `8883` verificando la CA incluida (`ca_cert.pem`) y el
   nombre común del certificado (el número de serie de la impresora).
3. Se suscribe a `device/<serie>/report` y publica `pushing.start` para
   recibir el estado completo; después fusiona las actualizaciones
   diferenciales.
4. Escribe un JSON pequeño en `~/.cache/omarchy-bambu-print.json`, que
   `BarWidget.qml` lee con `FileView` y dibuja con `ProgressRing.qml`.

## Solución de problemas

```bash
systemctl --user status bambu-print-monitor.service
journalctl --user -u bambu-print-monitor.service -f
cat ~/.cache/omarchy-bambu-print.json
omarchy agent look plugin ~/.config/omarchy/plugins/io.github.omarchyuser.bambu-print
```

## English

Omarchy top-bar widget for Bambu Lab 3D prints sent from Bambu Studio. Shows a
green circular progress ring with the percentage and the estimated time left,
plus a details popup on click. Auto-discovers the printer from Bambu Studio's
configuration, verifies its TLS certificate against Bambu's CA, and reads
(read-only) the local MQTT status feed with Python's standard library.

Install: clone into `~/.config/omarchy/plugins/io.github.omarchyuser.bambu-print`, run
`./install.sh`, then `omarchy bar put io.github.omarchyuser.bambu-print --section right`.

## Licencia

MIT — consulta [LICENSE](LICENSE).
