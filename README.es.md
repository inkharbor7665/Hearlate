# Hearlate

[![tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[简体中文](README.md) · [English](README.en.md) · **Español** · [Português (BR)](README.pt-BR.md)

Hearlate muestra subtítulos traducidos en vivo de las reuniones que se reproducen en tu equipo y genera al terminar una transcripción bilingüe con marcas de tiempo, un acta y una página interactiva de revisión. Está pensado para cualquier persona que necesite seguir y verificar reuniones en otro idioma. Tanto la aplicación de barra de menús en macOS como el [cliente independiente para Windows](windows/) graban el audio del sistema directamente, sin que ningún bot entre en la llamada.

**Descargar 1.0.8** · [Demostración interactiva](https://inkharbor7665.github.io/Hearlate/?lang=es) · [macOS · Apple Silicon](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-macOS-arm64.dmg) · [Windows · x64](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Windows-x64.exe) · [ZIP de demostración sin conexión](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Demo.zip) · [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/SHA256SUMS.txt)

> **Nota sobre la interfaz:** La aplicación de Mac se abre en chino simplificado y traduce al chino. La primera vez, elige **English**, **Español** o **Português (BR)** en la parte superior de la ventana principal; el idioma de traducción cambia a la vez. Después puedes cambiarlo en **Ajustes → General** (「设置 → 通用」 en la interfaz china), donde también puedes seguir el idioma del sistema. Si actualizas desde una versión anterior, tus idiomas no cambian. La aplicación de Windows solo está disponible en chino.

## Prueba una negociación en un minuto

Abre la **[demostración interactiva en el navegador](https://inkharbor7665.github.io/Hearlate/?lang=es)** (interfaz disponible en inglés, español, portugués y chino simplificado; diálogo hablado seleccionable en inglés, español o portugués), haz clic en **Probar reunión de ejemplo** dentro de la aplicación, o descomprime el paquete sin conexión y abre `index.html` (se abre en chino; elige tu idioma arriba a la derecha). No requiere instalación, clave de API, micrófono ni permisos de grabación. El diálogo es ficticio y el acta y las tareas se extraen localmente mediante reglas deterministas. La reproducción usa una voz local instalada en tu sistema si hay una disponible, o solo subtítulos temporizados en caso contrario. Todo se restablece al cerrar.

1. Pulsa **Reproducir** para escuchar si la cotización de Elena de USD 48.500,00 incluye flete. Pulsa cualquier marca de tiempo para volver a escuchar esa línea, o cambia el idioma hablado en la barra del reproductor.
2. Busca `flete` en ambas reuniones para comparar con la oferta inicial de USD 51.000,00. Borra la búsqueda y revisa **Condiciones de pago** y **Entrega y tareas**.
3. Abre **Tareas** para comprobar quién se comprometió a enviar el contrato y a confirmar el flete, y marca las tareas completadas.

![Revisión comercial comparada de dos reuniones ficticias (interfaz en inglés)](docs/review.en.png)

### Revisar tus propias reuniones

Abre **Revisión comercial** para examinar una reunión procesada o compararla lado a lado con una reunión anterior. Filtra por precios y cantidades, condiciones de pago o entrega y compromisos, y activa **Solo por revisar** para localizar posibles discrepancias en cifras, monedas, unidades o fechas. Las marcas de tiempo válidas del acta saltan directamente a ese momento de la grabación. Las comprobaciones se ejecutan localmente mediante reglas y pueden omitir casos: verifica siempre contra el audio original.

Antes de una reunión puedes elegir un glosario de cliente: gestiónalos en **Ajustes → Glosarios** en macOS, o guarda los términos con 「另存词库」 en Windows. Al usar servicios en la nube, los términos seleccionados pueden enviarse al proveedor. Las casillas de tareas de reuniones reales se guardan localmente (en `跟进.json` dentro de cada carpeta de reunión en Windows).

## Subtítulos en vivo y biblioteca de reuniones

![Ventana de subtítulos con las líneas anteriores, la traducción actual y el texto original (interfaz en inglés)](docs/caption-full.en.png)

El modo compacto muestra únicamente la traducción actual.

![Ventana de subtítulos compacta (interfaz en inglés)](docs/caption-compact.en.png)

La ventana principal lista todas tus reuniones. Haz clic en cualquier marca de tiempo verde para reproducir la grabación desde ese instante.

![Ventana principal con lista de reuniones, acta, tiempo de intervención y barra de reproducción (interfaz en inglés)](docs/main-window.en.png)

**Obtén el consentimiento de los participantes antes de grabar.** El audio del sistema incluye el sonido de todas las aplicaciones en tu equipo. Cierra reproductores y notificaciones innecesarias, y usa auriculares siempre que sea posible. Hearlate no incluye claves de API, modelos, certificados de firma ni grabaciones de ejemplo.

| Función | macOS | Windows |
| --- | --- | --- |
| Subtítulos en vivo | 12 servicios en la nube o reconocimiento en el dispositivo; reconecta ante cortes y pasa a modo local si está instalado | Solo xAI; reconecta ante cortes |
| Traducción y actas | 15 servicios, incluidos Ollama y LM Studio en tu equipo | xAI Grok o DeepSeek |
| Grabación | Pistas separadas de micrófono y sistema, exportadas como M4A estéreo | Audio del sistema y micrófono opcional, WAV estéreo |
| Formatos de archivo | Word (`.docx`), texto plano, HTML interactivo con audio, subtítulos, Markdown | Texto plano, HTML interactivo con audio |
| Entorno | Python incluido en la app | Electron incluido en el instalador |

Idiomas de reunión: detección automática o cualquiera de los idiomas en [languages.json](meeting_translate/languages.json).

## Instalar en macOS

Requiere un Mac con Apple Silicon y macOS 14.4 o posterior. No hace falta instalar Python, FFmpeg ni herramientas de línea de comandos.

1. Descarga el archivo `macOS-arm64.dmg` desde la [última versión](https://github.com/inkharbor7665/Hearlate/releases/latest), ábrelo y arrastra Hearlate a **Aplicaciones**.
2. Haz doble clic en Hearlate. Como la app aún no está notarizada por Apple, macOS avisará que no puede verificarla: pulsa **OK / Listo**.
3. Abre **Ajustes del Sistema → Privacidad y seguridad**, baja hasta el final y pulsa **Abrir de todos modos** junto a Hearlate. Solo es necesario la primera vez.
4. Comprueba los permisos en la ventana principal. En equipos compatibles, elige la opción gratuita y descarga los paquetes de idiomas o usa tu clave API. Puedes volver a abrir la ventana desde la barra de menús.

### Elegir servicios de reconocimiento de voz y traducción

Hearlate separa el **reconocimiento de voz** (audio a texto) de la **traducción y actas** (texto a subtítulos traducidos y resúmenes). En macOS puedes elegir cualquier proveedor en la nube para cada paso, o ejecutar ambos en tu Mac con el reconocimiento integrado de Apple / Whisper local y Ollama / LM Studio. Consulta la comparativa completa en [Choosing Speech Recognition and Translation Services](docs/services.en.md) (en inglés).

**Gratis** es la opción inicial en equipos compatibles con macOS 26 o posterior. Descarga los paquetes de reconocimiento y traducción de Apple. Puedes copiar la transcripción para pedirle el acta a una IA. También puedes elegir Hy-MT local o Google, que recibe el texto.

**Tu propia clave API** es la opción inicial en versiones anteriores. En Conexión rápida puedes elegir un proveedor todo en uno (se recomienda **xAI Grok** u **OpenAI**, y también están **Google Gemini**, **Alibaba Cloud Model Studio (Qwen)**, **Groq** y **Mistral**) y pegar una sola clave para reconocimiento, traducción y actas automáticas. El proveedor elegido recibe audio y texto y cobra por uso. También puedes combinar proveedores. La tabla siguiente se refiere a esta opción.

| Función | Qué hace | Si no está configurado |
| --- | --- | --- |
| Reconocimiento de voz (nube o local) | Convierte el audio de la reunión en texto | No se puede iniciar la reunión salvo que elijas reconocimiento local |
| Traducción y actas (nube o modelo local) | Traduce subtítulos y redacta el acta | Solo muestra el texto original; el procesamiento posterior espera a que lo configures |

Los proveedores en la nube requieren tu propia cuenta y facturan por uso; el botón **Obtener clave** abre la página correspondiente. Las claves se guardan en el Llavero de macOS y nunca se escriben en archivos de configuración ni registros.

### Reconocimiento en el dispositivo (opcional)

Cuando tanto el reconocimiento en vivo como el posterior se configuran en modo local, el audio nunca sale de tu Mac. La traducción y las actas siguen usando internet salvo que también cambies la traducción a **Ollama** o **LM Studio**.

- **Reconocimiento integrado de Apple** — requiere macOS 26 o posterior. Descarga los paquetes de idioma necesarios en **Ajustes → Servicios**.
- **Whisper local** — pulsa **Instalar** en la misma pestaña para descargar ~2 GB de componentes y modelo (requiere 6 GB de espacio libre).

Cuando está listo, el reconocimiento local toma el relevo automáticamente en los subtítulos si se corta la conexión.

### Actualizar y desinstalar

- **Actualizar:** Hearlate comprueba una vez al día si hay una versión nueva y avisa en la ventana principal y en el menú. Nunca descarga ni instala nada por su cuenta. Para actualizar, cierra Hearlate y sustituye la copia anterior en Aplicaciones por la nueva versión. Se conservan reuniones, ajustes y claves del Llavero. macOS puede pedirte volver a autorizar la app y los permisos de grabación.
- **Desinstalar:** Elimina primero las claves en Ajustes y arrastra Hearlate a la Papelera. Las reuniones y ajustes están en `~/Library/Application Support/Hearlate`; borra esa carpeta si ya no la necesitas.

### Instalar desde el código fuente

Solo necesitas las herramientas de línea de comandos de Xcode (`xcode-select --install`). Luego ejecuta desde la raíz del proyecto:

```bash
./install.sh
```

El script descarga una versión fijada de Python dentro del paquete de la app e instala en `~/Applications/Hearlate.app` sin usar `sudo`. Si el destino ya existe, se detiene sin sobrescribir. Añade `--with-local` para instalar también Whisper local.

## Usar Hearlate en macOS

### Durante la reunión

1. Pulsa **Iniciar reunión** en la ventana principal, o **Iniciar reunión…** desde el icono de la barra de menús. El nombre y los términos adicionales son opcionales. Si varias personas comparten un mismo Mac, cambia **Modalidad** a **Presencial** para seguir el micrófono.
2. Revisa **Comprobación previa**. La primera vez concede permisos de micrófono y audio del sistema cuando macOS los solicite, y si quieres usa **Prueba de sonido**.
3. Pulsa **Iniciar grabación**. La ventana de subtítulos muestra solo a la otra parte. Pasa el cursor por encima para ajustar el tamaño de fuente, activar el modo compacto, marcar momentos clave, retroceder o terminar.
4. Haz clic en los subtítulos para revisar lo dicho. Abajo puedes anotar una nota, preguntar qué se acaba de decir, pedir ayuda para responder o traducir lo que quieres decir al idioma de la otra parte.
5. Si seleccionaste un idioma equivocado y no aparece texto, la ventana avisa. Puedes cambiar el idioma durante la reunión con **Idioma de la reunión**, en el icono de la barra de menús, y volver a transcribir el último minuto.
6. Pulsa **Terminar** y espera al procesamiento en segundo plano. Cuando acabe, podrás abrir la reunión desde la ventana de subtítulos o el menú.

Cuando Zoom, Teams u otras apps de videollamada usan el micrófono, Hearlate pregunta si deseas grabar (nunca empieza solo). Puedes desactivarlo en **Ajustes → General**, donde también puedes configurar atajos globales para grabar y marcar momentos clave (desactivados por defecto).

### Después de la reunión

- **Audio faltante** — En Mac, las interrupciones se muestran por pista. Selecciona un intervalo para escuchar desde dos segundos antes. Reanudar la grabación no recupera el audio perdido.
- **Leer y escuchar:** El acta resalta números, importes y fechas. Tus notas, marcadores y el tiempo hablado por cada persona aparecen en la misma página. En reuniones largas puedes dividir por temas y navegar por índice.
- **Tareas:** Las tareas pendientes de todas tus reuniones se agrupan en una lista única; puedes marcarlas como hechas o enviarlas a Recordatorios de Apple.
- **Buscar y preguntar:** Busca en todo el archivo o haz preguntas sobre una reunión o sobre todas, con citas y marcas de tiempo. Consulta **Resumen previo** antes de una reunión de seguimiento.
- **Editar:** Renombra reuniones y ponentes, corrige palabras mal transcritas, rehace el acta con otra plantilla, retraduce a otro idioma, vuelve a transcribir desde el audio guardado o añade términos al glosario.
- **Exportar y compartir:** Exporta en 6 formatos (SRT, VTT, Markdown, CSV, JSON, texto plano), redacta un borrador de correo de seguimiento o envía el acta a Feishu, DingTalk, WeCom, Slack o un webhook propio (siempre con confirmación previa). Haz clic derecho sobre un párrafo para guardar ese fragmento de audio.
- **Importar:** Procesa grabaciones de audio o vídeo existentes (varios archivos o carpetas completas; los archivos originales solo se leen).
- **Limpiar:** Comprueba cuánto espacio ocupan las grabaciones en **Ajustes → General** y envía audios antiguos a la Papelera conservando transcripciones y actas.

Cada reunión se guarda en una carpeta con `Reproducción.html`, `Acta.docx`, `Transcripción (original y traducción).docx`, `Transcripción.txt` y `Audio.m4a`. Los nombres siguen el idioma de la interfaz cuando se procesa la reunión por primera vez y después no cambian; las reuniones antiguas conservan sus nombres en chino. Si mueves la carpeta, mantén juntos el audio y la página HTML. En el M4A estéreo, el canal izquierdo es tu micrófono y el derecho es el audio del sistema.

**Las actas las redacta una IA y pueden contener errores de reconocimiento.** Las marcas de tiempo solo se validan para comprobar que corresponden a un segmento existente. Verifica siempre importes, fechas, compromisos y atribución de hablantes con la grabación.

Todo el procesamiento posterior también está disponible por línea de comandos, junto con un servidor MCP de solo lectura para herramientas como Claude Desktop. Consulta [Command Line and AI Tools (MCP)](docs/command-line.en.md) (en inglés).

## Flujo de datos y privacidad

- Con reconocimiento en la nube, los subtítulos en vivo envían el audio del sistema y el glosario; el procesamiento posterior envía segmentos de ambas pistas y el glosario. Los servicios pueden facturar por uso.
- **Pasar el reconocimiento a modo local sigue enviando texto a un servicio de traducción en línea**, salvo que elijas también Ollama o LM Studio (sin proveedor de respaldo en la nube). El servicio de traducción recibe intervenciones, contexto reciente y glosario; al redactar el acta recibe también título, hora, transcripción completa y tus notas. Si hay proveedor de respaldo, recibe lo mismo cuando falla el principal. Detalles en [What each service receives](docs/services.en.md#what-each-service-receives).
- Con un servicio de traducción configurado, **las actas en vivo, la calibración de subtítulos y la corrección de términos están activadas por defecto**. Durante la reunión envían continuamente intervenciones, traducciones y glosario a ese servicio; las actas en vivo envían también tus notas y el título. Esto aumenta el uso y el coste. Puedes desactivarlas en los ajustes generales y de subtítulos. La ruta gratuita nunca llama a un servicio en línea para estas funciones.
- **Ocultar ventanas al compartir pantalla** es solo una petición al sistema. Las versiones recientes de macOS y algunas apps de reuniones la ignoran, así que otros podrían ver las ventanas. En reuniones importantes, comparte una sola ventana.
- Activar **Ocultar números** en **Ajustes → Servicios** sustituye teléfonos, correos, documentos de identidad chinos y números de tarjeta por marcadores antes de enviar texto a la traducción en la nube. No oculta nombres ni direcciones, y el reconocimiento en la nube sigue recibiendo el audio original.
- Enviar tareas a Recordatorios solo crea elementos nuevos; nunca modifica ni borra los existentes.
- La lectura de Calendario está desactivada por defecto. Al activarla es de solo lectura; los nombres de asistentes se añaden al glosario de reconocimiento.
- La comprobación diaria de versiones consulta en GitHub el número de la última versión. No envía contenido de las reuniones ni ajustes; GitHub ve tu dirección IP, como cualquier sitio web. Puedes desactivarla en **Ajustes → General**.
- Enviar a grupos de chat solo comparte el acta y las tareas, siempre tras tu confirmación manual. Las URL de webhook se guardan en el Llavero.
- Grabaciones, transcripciones, estados y archivos permanecen en tu equipo sin cifrado propio de Hearlate. Si eliges una carpeta sincronizada en la nube, aplican las reglas de ese servicio.
- El procesamiento posterior comprueba el número de pistas y la duración. Solo tras completarse todo con éxito se mueven a la Papelera las grabaciones temporales gestionadas por la app (o se conservan si `keep_raw` está activo). Si falla la traducción o el acta, el audio y los resultados parciales se conservan para reintentar desde el menú al recuperar conexión.

## Configuración de macOS

El directorio de datos predeterminado es `~/Library/Application Support/Hearlate`. La mayoría de opciones se ajustan en Ajustes o editando `config.json` en ese directorio y reiniciando. Los valores por defecto compartidos entre Swift y Python están en [defaults.json](meeting_translate/defaults.json). Una configuración inválida impide iniciar la reunión para evitar usar un modo inesperado.

| Clave | Descripción |
| --- | --- |
| `language`, `target_language` | Idioma de la reunión (`auto` o código en [languages.json](meeting_translate/languages.json)) e idioma destino de traducción (`zh-Hans` en una instalación nueva; cambia con el idioma de interfaz que elijas la primera vez) |
| `live_asr`, `final_asr` | Proveedor de reconocimiento en vivo y posterior (por defecto `xai`). Ver [Choosing Services](docs/services.en.md) |
| `chat_provider` | Proveedor de traducción y actas; vacío usa DeepSeek |
| `live_model`, `final_model`, `summary_model` | Modelos para subtítulos en vivo, traducción completa y actas; vacío usa los predeterminados |
| `chat_base_url`, `stt_base_url` | URLs personalizadas (solo HTTPS, salvo localhost). Claves y contenido se envían a esa dirección |
| `keychain_service`, `chat_key_service` | Nombres de servicio personalizados en el Llavero (normalmente vacíos) |
| `meeting_context`, `vocabulary` | Contexto opcional de la reunión y vocabulario general separado por comas |
| `customer_glossaries` | Mapa de glosarios por nombre a términos separados por comas |
| `detect_meetings` | Preguntar si grabar cuando una app de reuniones activa el micrófono |
| `check_updates` | Consultar GitHub una vez al día y avisar si hay una versión nueva (activado por defecto) |
| `record_hotkey`, `mark_hotkey` | Atajos globales para grabar y marcar momentos (p. ej. `control+option+M`); vacío desactiva |
| `use_calendar` | Rellenar título y asistentes desde Calendario (desactivado por defecto) |
| `caption_size`, `caption_opacity` | Tamaño de letra y opacidad del fondo de subtítulos |
| `caption_original`, `caption_highlight`, `compact` | Mostrar original, resaltar cifras/fechas, modo compacto |
| `echo_reduction`, `diarize` | Supresión de eco posterior (solo copia de reconocimiento) y separación de ponentes |
| `whisper_model`, `model_cache` | ID o ruta absoluta del modelo Whisper local y carpeta de caché |
| `python` | Vacío usa el Python integrado; un intérprete propio requiere [requirements.txt](requirements.txt) y [requirements-local.txt](requirements-local.txt) |
| `output_dir`, `trash_dir`, `keep_raw` | Carpeta de archivos, carpeta de Papelera y opción para conservar grabaciones temporales |

Para proveedor de respaldo, plantillas de acta, correcciones automáticas, sincronización de notas Markdown y exportación automática, consulta [Related settings](docs/services.en.md#related-settings).

Las rutas aceptan rutas absolutas y `~/`; las relativas se resuelven desde el directorio de datos. Los términos del glosario se combinan por prioridad (sesión → glosario elegido → vocabulario general), deduplicados hasta 100 términos de hasta 50 caracteres. Ejemplo de `config.json`:

```json
{
  "language": "en",
  "target_language": "es",
  "output_dir": "~/Documents/MeetingNotes",
  "vocabulary": "Milestone, Review",
  "customer_glossaries": {"Reunión semanal": "Sprint, Roadmap"},
  "keep_raw": true
}
```

### Rutas personalizadas y variables de entorno

| Variable | Uso |
| --- | --- |
| `MEETING_INSTALL_DIR` | Directorio de instalación de `install.sh` (por defecto `~/Applications`) |
| `MEETING_HOME` | Directorio de datos personalizado; usa la misma ruta absoluta al instalar y al iniciar |
| `MEETING_OUTPUT_DIR`, `MEETING_LOG_DIR` | Sobrescriben en ejecución las carpetas de archivo y registros (por defecto `Archives` y `Logs`) |
| `MEETING_KEEP_RAW=1` | Conservar grabaciones temporales en la ejecución actual |
| `XAI_API_KEY`, `DEEPSEEK_API_KEY` (y otras variables `env` de proveedores) | Pasar claves al iniciar desde terminal (prioritarias sobre el Llavero; no se leen desde Finder) |
| `MEETING_KEYCHAIN` | Archivo de Llavero alternativo para desarrollo y pruebas |
| `MEETING_SIGN_ID` | Identidad local de firma de código al compilar (por defecto firma ad-hoc) |
| `MEETING_BUILD_CACHE` | Caché del paquete de Python al compilar (por defecto `~/Library/Caches/Hearlate-build`) |

Si ya tienes un modelo MLX Whisper en disco, establece `whisper_model` a su ruta absoluta antes de instalar el reconocimiento local para evitar descargarlo de nuevo.

### Solución de problemas

- **No se abre / desarrollador no verificado:** Sigue el paso 3 de [Instalar en macOS](#instalar-en-macos). Si no ves «Abrir de todos modos», haz doble clic una vez en la app y vuelve a mirar en Privacidad y seguridad.
- **No aparecen subtítulos:** Abre **Comprobación previa** en la vista de inicio de reunión, ejecuta **Prueba de sonido** para comprobar el audio del sistema y revisa el idioma de la reunión. Si cambiaste de proveedor, pulsa **Probar** en **Ajustes → Servicios**.
- **Aviso de que el audio no se está guardando:** El disco está lleno o no se puede escribir en él. La grabación continúa sola al liberar espacio; la parte que no se guardó queda en silencio y no se puede recuperar.
- **Aviso de que el micrófono no está conectado:** Hearlate se reconecta automáticamente. Si no lo consigue, elige otro micrófono en **Ajustes del Sistema → Sonido → Entrada**.
- **Falla la instalación del reconocimiento local:** Revisa red y espacio en disco y vuelve a pulsar **Instalar** (reutiliza lo ya descargado). Consulta `Logs/local-install.log`.
- **Falla el procesamiento posterior:** Revisa `Logs/finalize.log`, `status/` y `录制中/` sin borrar la grabación. Las respuestas explícitamente vacías quedan en blanco; los timeouts o tiempos faltantes se reintentan (y pasan a local si está instalado). Los errores de red o clave detienen el proceso y reintentar completa solo lo pendiente.
- **Consultar códigos de error:** Los errores posteriores están en `Logs/finalize.log` y los de la sesión en vivo en `Logs/app.log`. Los registros solo guardan tipo y código de error, nunca el contenido de las respuestas.
- **Reprocesar una reunión desde terminal:** Normalmente usa **Reintentar reuniones pendientes** en el menú. Para ejecutarlo manualmente sobre una carpeta con `meta.json` y al menos una pista WAV:

```bash
RES="/Applications/Hearlate.app/Contents/Resources"
DATA="${MEETING_HOME:-$HOME/Library/Application Support/Hearlate}"
MEETING_KEEP_RAW=1 "$RES/python/bin/python3.12" -IB "$RES/py/finalize.py" "$DATA/录制中/<carpeta-reunion>"
```

| Registro | Causa habitual |
| --- | --- |
| `MissingKeyError` | Falta la clave correspondiente en el Llavero |
| `HTTP 400` | Clave no válida (p. ej. xAI), nombre de modelo o parámetro incorrecto |
| `HTTP 401` | Clave no válida (p. ej. DeepSeek u otro proveedor) |
| `HTTP 402` | Saldo insuficiente |
| `HTTP 403` | La cuenta no tiene permiso para ese modelo o servicio |
| `HTTP 429` | Demasiadas solicitudes o cuota agotada |
| `HTTP 5xx` | Error del servidor del proveedor; reintenta más tarde |
| `URLError`, `TimeoutError`, `NSURLErrorDomain` | Sin red o tiempo agotado (si incluye código HTTP, guíate por el código HTTP) |

## Windows

<img src="docs/windows-home.png" width="420" alt="Pantalla principal de Windows (interfaz en chino)">

Descarga y ejecuta el [instalador de Windows x64](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Windows-x64.exe). Se instala para tu usuario e incluye Electron, sin necesidad de instalar Node.js. El instalador no está firmado, por lo que Windows puede avisar de editor desconocido; verifica el origen y el [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/SHA256SUMS.txt).

Para ejecutarlo desde el código fuente necesitas Node.js 22 y npm. En PowerShell desde la raíz del proyecto:

```powershell
Set-Location windows
npm ci
npm start
```

Windows usa una clave de **xAI Grok** para reconocimiento, traducción y actas. Puedes seguir usando **DeepSeek** para traducción y actas. Las claves se guardan con `safeStorage` de Electron y la app rechaza guardarlas si el cifrado del sistema no está disponible; cámbialas o elimínalas en 「管理密钥」 (Gestionar claves). Se requiere un dispositivo de reproducción activo; el micrófono es opcional. Windows puede mostrar un aviso de uso compartido de pantalla, pero solo se guarda audio.

Los datos de la app se guardan en `%APPDATA%\Hearlate` y las reuniones en `Hearlate` dentro de Documentos (puedes sobrescribirlos con rutas absolutas mediante `MEETING_HOME` y `MEETING_OUTPUT_DIR`). Windows es un código independiente: no lee el `config.json` de macOS y no tiene respaldo local con Whisper.

## Desarrollo y pruebas

Se agradecen informes de fallos, mejoras de documentación y pull requests. Consulta [CONTRIBUTING.md](CONTRIBUTING.md), [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) y [Discussions](https://github.com/inkharbor7665/Hearlate/discussions). Reporta vulnerabilidades en privado según [SECURITY.md](SECURITY.md). Los cambios de versión están en [CHANGELOG.md](CHANGELOG.md) (en chino).

- `./build.sh` o `./build.sh --dry` compila, firma y verifica un paquete temporal de la app sin instalarla ni abrirla. Con `--with-runtime` incluye Python.
- `bash tests/run.sh` ejecuta pruebas sin conexión de Swift y Python en una sesión de escritorio de macOS (solo requiere Xcode Command Line Tools; usa directorio de datos temporal, Llavero temporal, audio sintético y servidores simulados).
- `./package.sh` genera el DMG de macOS en `dist/`.
- Al subir una etiqueta `v*`, CI compila automáticamente el DMG de macOS, el instalador de Windows, el ZIP de demostración y `SHA256SUMS.txt` como borrador de release.
- `bash tests/preview.sh` genera vistas previas ficticias en una carpeta temporal (usadas para las capturas de macOS en `docs/`). Por defecto genera la interfaz en chino; añade `en`, `es` o `pt-BR` para otro idioma. Las capturas en inglés terminan en `.en.png`.
- En `windows/`, ejecuta `npm ci` y luego `npm test` (requiere Google Chrome para las pruebas de interfaz y sesión de escritorio para Electron). `npm run dist` empaqueta el instalador de Windows.
- Con Ruff instalado, ejecuta `ruff check .` y `ruff format --check .`.

| Código fuente | Responsabilidad |
| --- | --- |
| `MeetingTranslate.swift`, `Configuration.swift` | Arranque, grabación, ciclo de reunión y configuración |
| `windows/review/` | Página compartida de demostración sin conexión y revisión comercial |
| `UI/` | Vistas SwiftUI de macOS (subtítulos, ventana principal, ajustes, barra de menús); estilos en `Theme.swift` |
| `Services.swift`, `Settings.swift` | Catálogo de proveedores, Llavero, instalador opcional de reconocimiento local |
| `LiveSpeech.swift`, `LiveWorker.swift`, `LiveRouting.swift`, `LiveTranslate.swift` | Reconocimiento en vivo en nube y local, reconexión y traducción en vivo |
| `Privacy.swift` | Ocultación de números sensibles antes de la traducción en la nube |
| `Updates.swift` | Comprobación diaria de versiones nuevas |
| `Sentences.swift`, `Glossary.swift`, `MeetingNotes.swift` | Segmentación de frases, fusión de glosarios, notas y marcadores |
| `CaptionWatch.swift`, `RecordingWatch.swift`, `AudioClip.swift` | Detección de falta de texto o idioma equivocado, audio sin guardar o micrófono desconectado; recorte de fragmentos de audio |
| `MeetingDetector.swift`, `MeetingCalendar.swift`, `TodoReminders.swift`, `HotKey.swift` | Detección de apps de reunión, Calendario, Recordatorios y atajos globales |
| `system-speech/` | Binario auxiliar para el reconocimiento integrado de Apple |
| `runtime.sh`, `package.sh`, `install_local.py` | Empaquetado de Python, DMG e instalador de Whisper local |
| `hearlate.py`, `live_worker.py`, `finalize.py` | Puntos de entrada Python invocados por Swift |
| `meeting_translate/config.py`, `defaults.json`, `providers.json` | Resolución de rutas, valores predeterminados, validación y catálogo de proveedores |
| `audio.py`, `speech.py`, `cloud.py`, `local.py`, `system.py`, `live.py` | Segmentación de audio, reconocimiento nube/Whisper/Apple y worker en vivo |
| `transcription.py`, `quality.py`, `translation.py` | Reintentos, deduplicación, verificación, traducción y actas |
| `pipeline.py`, `archive.py`, `playback.py`, `exports.py` | Flujo posterior, recuperación de estado, archivo y exportación |
| `library.py`, `assistant.py`, `todos.py`, `notes.py`, `push.py`, `mcp.py` | Búsqueda, preguntas y borradores, tareas, notas, envío a chats y servidor MCP |
| `windows/` | Cliente independiente de Electron y pruebas |

## Licencia

El código fuente se distribuye bajo la [Licencia MIT](LICENSE). Los componentes de terceros, modelos y servicios en la nube se rigen por sus propios términos.
