# Spohrdz

Reproductor de música personal para Android con motor nativo en **Rust** y UI en **Flutter** altamente personalizable en colores, transparencias y glassmorphism.

## Características
- **Motor nativo en Rust (`rust_core/`):**
  - Búsqueda y streaming de pistas oficiales de YouTube Music (InnerTube) con filtro anti-videoclip y paginación.
  - Metadatos limpios, géneros y portadas HD 800x800 (Deezer + iTunes + YouTube Music).
  - Base de datos SQLite 100% local por dispositivo (sin servidores ni cuentas externas).
  - Motor de recomendación híbrido: Radio neuronal (`RDAMVM`) + re-ranking con afinidades locales.
  - Modo Offline con descargas reproducibles dentro de la app.
  - Importación de playlists por URL desde Spotify (playlists y álbumes públicos) y YouTube / YouTube Music.
- **UI Flutter + Audio en Segundo Plano (`lib/`):**
  - Reproducción en segundo plano con notificación multimedia nativa y controles en pantalla de bloqueo (`audio_service` + `just_audio`).
  - Estudio de Audio: Fade-In/Fade-Out suave, Ecualizador DSP de 5 bandas + 7 presets, Loudness Enhancer, velocidad y Sleep Timer.
  - Estudio de Tema: colores dinámicos desde la carátula, transparencias configurables, blur, imagen de fondo propia, presets y compartir temas en JSON.
  - Encuesta inicial de artistas estilo Spotify con expansión de artistas similares y perfiles completos de artista.
  - Auto-actualización integrada desde **GitHub Releases**.

## Compilación
1. Compilar librerías Rust para Android:
   ```bash
   cd rust_core
   cargo build --release --target aarch64-linux-android
   cargo build --release --target armv7-linux-androideabi
   ```
2. Copiar los `.so` a `android/app/src/main/jniLibs/arm64-v8a/` y `armeabi-v7a/`.
3. Compilar el APK:
   ```bash
   flutter build apk --release --target-platform android-arm,android-arm64
   ```
