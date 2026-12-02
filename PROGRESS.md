# GlassPlay — Текущий статус (Release APK)

## Сборка и проверка
- `flutter test`: `00:00 +8: All tests passed!`
- `flutter analyze`: 0 errors, 0 warnings (`11 issues found`, только info hints).
- `flutter build apk --release --target-platform android-arm64`: `build\app\outputs\flutter-apk\app-release.apk` (`68.4MB`).
- Установка и запуск на Poco X7 Pro (`8PF6T4VGLZRKCI9T`): `Performing Streamed Install: Success`, запущен `com.glassplay.glassplay/.MainActivity`.

## Реализовано
1. **Поиск по российским трекерам (JacRed) вместо Debrid**:
   - Удалён `lib/core/services/debrid_service.dart` и все ссылки на `DebridProvider`.
   - `lib/core/services/jacred_service.dart`: `JacRedTorrent` и `JacRedService` (`/api/v1.0/torrents` с фоллбэком без `exact=true`, фильтрация по типу/году, дедупликация по `btih`, ранжирование по сезону, сидам и качеству).
   - `lib/core/services/stremio_service.dart`: добавлены `magnetUri` и `seeders` в `StremioStream`, `buildMagnetUri` поддерживает прямые magnet-ссылки с фоллбэк-трекерами.
   - `lib/core/theme/glass_theme.dart`: в `AppSettings` добавлены `jacRedEnabled` (`true`), `jacRedUrl` (`https://jr.maxvol.pro`), `jacRedApiKey` (`''`).
   - `lib/ui/screens/media_detail_screen.dart`: параллельный поиск **JacRed + Stremio-аддоны + TorrServer**, вкладки по источникам со счётчиками, бейдж `RU` для раздач JacRed, выбор движка `Rust P2P` / `TorrServer`.
   - `lib/ui/screens/settings_screen.dart`: секция «Поиск торрентов (JacRed — РФ трекеры)» с переключателем, URL-полем, кнопкой сброса на `jr.maxvol.pro`, API-ключом и проверкой `ping`.
2. **Ранее реализованные модули (без изменений)**:
   - Плавность 120Hz (постоянный worker `Isolate` в `RustBridge`, `useBlur: false` на карточках, пауза aurora и поллинга в фоне).
   - Тема Material Design 3 + акценты.
   - 4K GPU-апскейлер (`cas_sharpen.glsl`, `anime_upscale.glsl`) и Auto Frame Rate (AFR).
   - Онлайн-субтитры (`opensubtitles-v3.strem.io`), AniSkip и категория «Аниме».
