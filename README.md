# pdfGo!

Lector y editor de PDF para Android inspirado en Adobe Acrobat Reader — **100% gratis, offline, sin cuentas, sin muros de pago y sin funciones intrusivas de IA**.

## Características incluidas

- **Visor rápido basado en PDFium (`pdfrx`)**:
  - Desplazamiento continuo vertical o página por página horizontal.
  - Zoom fluido con pellizco, doble toque y controles rápidos.
  - Modos de color: **Original**, **Modo Noche (invertido)** y **Sepia**.
  - Buscador de texto completo con resaltado en vivo y navegación entre coincidencias.
  - Soporte para **PDFs protegidos con contraseña** (bancos, estados de cuenta, recibos).
  - Índice de capítulos del PDF, marcadores propios y cuadrícula de miniaturas.
- **Biblioteca local e integración nativa con Android**:
  - Pestañas de **Recientes** (con barra de progreso de lectura), **Favoritos**, **Archivos** y **Herramientas**.
  - Soporte nativo para **"Abrir con pdfGo!"** y **Compartir** desde WhatsApp, Archivos, Descargas o correo.
  - Documento interactivo de bienvenida generado automáticamente al abrir por primera vez.
- **Anotaciones, Formularios y Firmas**:
  - Selección de texto directa para **Resaltar**, **Subrayar** o **Tachar**.
  - **Dibujo libre** (lápiz/marcador con colores y grosor ajustable).
  - **Notas adhesivas** editables y arrastrables.
  - **Rellenado de texto / formularios** en cualquier parte de la página.
  - **Firmas digitales**: dibuja y guarda tus firmas para colocarlas, moverlas y escalarlas sobre cualquier documento.
  - **Exportación a PDF real**: guarda o comparte una copia estándar `.pdf` con todas tus anotaciones y firmas integradas.
- **Herramientas de páginas 100% offline**:
  - **Unir PDFs** sin pérdida vectorial.
  - **Dividir / Extraer páginas** (visualmente o por rangos como `1-3, 5`).
  - **Organizar y Rotar páginas** (reordenar, girar 90° o eliminar páginas).

## Cómo ejecutar o generar el APK

Conecta tu teléfono Android (con depuración USB) o abre un emulador desde Android Studio y ejecuta en tu terminal:

```bash
flutter run
```

Para generar el archivo `.apk` instalable de producción:

```bash
flutter build apk --release
```

El instalador quedará en `build/app/outputs/flutter-apk/app-release.apk`.
