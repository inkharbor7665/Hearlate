# Hearlate · Asistente de IA para reuniones multilingües

[简体中文](README.md) · [English](README.en.md) · **Español** · [Português (BR)](README.pt-BR.md)

[![Tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml) [![MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) [**v1.0.10**](https://github.com/inkharbor7665/Hearlate/releases/tag/v1.0.10)

**Sigue la reunión con subtítulos bilingües y un acta en vivo. Pulsa una marca de tiempo para volver a escuchar la oferta exacta.**

Hearlate graba el audio del sistema en macOS y Windows y, si quieres, el micrófono en otro canal. Ningún bot entra en la reunión. Las grabaciones y los documentos se guardan en tu equipo.

**[▶ Probar una negociación](https://inkharbor7665.github.io/Hearlate/demo/?lang=es)**　·　[Sitio web (en chino)](https://inkharbor7665.github.io/Hearlate/)　·　[macOS · Apple Silicon](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/Hearlate-1.0.10-macOS-arm64.dmg)　·　[Windows · x64](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/Hearlate-1.0.10-Windows-x64.exe)

[Demo sin conexión](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/Hearlate-1.0.10-Demo.zip) · [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/SHA256SUMS.txt) · [Guía de instalación y uso](docs/guide.es.md)

![Subtítulos flotantes con botón para ocultarlos](docs/caption-full.es.png)

## Sigue la conversación desde el primer minuto

Elige el glosario del cliente y el idioma de la reunión. Coloca los subtítulos junto a la videollamada o pulsa el icono del ojo para ocultarlos sin interrumpir la grabación. Si pierdes el hilo, consulta la frase original o pregunta al asistente.

El **acta en vivo** recoge los temas, las decisiones y las tareas a medida que avanza la conversación. Hearlate revisa los subtítulos según el contexto y usa el glosario para corregir nombres y términos técnicos.

![Vista dividida en Mac con subtítulos bilingües, temas y tareas](docs/live.es.png)

## ¿La oferta de 48.500 USD incluye el flete?

[Abre dos negociaciones ficticias](https://inkharbor7665.github.io/Hearlate/demo/?lang=es) y busca «flete» para comparar la oferta con los 51.000 USD iniciales. Pulsa una marca de tiempo para escuchar a Elena y revisa quién se comprometió a enviar el contrato el viernes. La demo funciona sin instalación, clave de API ni permisos de grabación.

[![Compara las dos ofertas y abre la demo](docs/review.es.png)](https://inkharbor7665.github.io/Hearlate/demo/?lang=es)

## Recupera acuerdos de reuniones anteriores

Pregunta «¿Cuándo hablamos de un anticipo del 30 %?» y consulta la reunión correspondiente. Reúne las tareas pendientes, redacta un correo de seguimiento o envía el acta a un grupo. Ambas aplicaciones importan audio y vídeo y exportan documentos de Word, subtítulos y Markdown.

[Biblioteca en Mac](docs/main-window.es.png) · [Subtítulos compactos](docs/caption-compact.es.png) · [Conexión rápida en Windows](docs/windows-home.es.png)

## Elige tu plataforma

| Función | macOS | Windows |
| --- | --- | --- |
| Instalación | Chip de Apple, macOS 14.4 o posterior, sin notarización | x64, instalador sin firma |
| Conexión rápida | Alibaba Cloud Model Studio, OpenAI, xAI Grok, Google Gemini, Groq, Mistral | Igual que en macOS |
| Servicios personalizados | Elige voz y traducción por separado, con opción de reconocimiento local | Varios servicios de voz en la nube y elección independiente del proveedor de traducción y actas |
| Sin clave | Voz y traducción de Apple en equipos compatibles con macOS 26 o posterior. El modo gratuito no genera actas automáticas | Prueba la demo. Las reuniones reales requieren un servicio de voz |
| Audio de dos canales | M4A | WAV |

Ambas aplicaciones se inician en chino simplificado. Puedes elegir español, inglés o portugués de Brasil en la primera pantalla.

**¿Cuánto cuesta con tu propia clave?** Según nuestra estimación, entre 0,30 y 8,50 USD por hora de reunión, según el proveedor. [Comparar proveedores y precios (inglés)](docs/choose-service.en.md)

[Instalar en macOS](docs/guide.es.md#mac) · [Instalar en Windows](docs/guide.es.md#windows) · [Proveedores y datos en Mac (inglés)](docs/services.en.md)

## Flujo de datos y privacidad

**Pide permiso antes de grabar.** El audio del sistema puede incluir otras aplicaciones. Comprueba si la ventana se oculta antes de compartir la pantalla, ya que algunos sistemas ignoran esta opción. Hearlate no cifra los archivos locales de las reuniones.

El servicio de voz en la nube recibe el audio. El de traducción puede recibir transcripciones, términos del glosario y notas. Al configurar la IA, el acta en vivo, la revisión de subtítulos y la corrección de términos se activan por defecto y pueden generar costes adicionales. Puedes desactivarlas en Ajustes. Contrasta las cifras y fechas importantes con la grabación.

## Comentarios

¿Algo no funciona o echas en falta una función? [Rellena el formulario](https://inkharbor7665.github.io/Hearlate/#feedback). No necesitas cuenta de GitHub. El formulario está en chino y pide iniciar sesión en Tencent Docs con WeChat, QQ o un número de teléfono, pero puedes responder en español. Si no tienes ninguno, [abre una incidencia en GitHub](https://github.com/inkharbor7665/Hearlate/issues/new/choose). No incluyas grabaciones, transcripciones reales ni claves de API.

## Recursos

[Guía de instalación y uso](docs/guide.es.md) · [CLI y MCP (inglés)](docs/command-line.en.md) · [Cambios](CHANGELOG.md) · [Contribuir](CONTRIBUTING.md) · [Seguridad](SECURITY.md) · [MIT](LICENSE)
