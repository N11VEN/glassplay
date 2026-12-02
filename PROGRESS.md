# GlassPlay — Текущий статус (v1.0.1+2, GitHub OTA)

## Репозиторий и релиз
- GitHub: `https://github.com/N11VEN/glassplay`
- Первый релиз: `https://github.com/N11VEN/glassplay/releases/tag/v1.0.1` (`glassplay-v1.0.1-arm64.apk`)
- Локальный APK: `C:\Users\Elena\.gemini\antigravity\scratch\glassplay\build\app\outputs\flutter-apk\app-release.apk` (`68.5MB`)
- Устройство Poco X7 Pro (`8PF6T4VGLZRKCI9T`): установлен и запущен (`Performing Streamed Install: Success`).

## Проверки
- `flutter test`: `00:00 +9: All tests passed!`
- `flutter analyze`: 0 errors, 0 warnings (`12 issues found`, только info hints).

## OTA-обновления (по воздуху)
- `android/app/src/main/res/xml/file_paths.xml`, `AndroidManifest.xml`, `MainActivity.kt`, `lib/core/services/platform_service.dart`: нативная проверка версии (`getAppVersion`), запрос разрешения `REQUEST_INSTALL_PACKAGES` (`canInstallPackages` / `openInstallPermissionSettings`) и запуск системного установщика через `FileProvider` (`installApk`).
- `lib/core/services/ota_update_service.dart`: проверка `https://api.github.com/repos/N11VEN/glassplay/releases/latest`, сравнение версий, выбор `arm64` APK и потоковое скачивание с прогрессом.
- `lib/ui/widgets/ota_update_dialog.dart`, `lib/ui/screens/home_screen.dart`, `lib/ui/screens/settings_screen.dart`: тихая проверка через 3 сек после запуска, диалог с changelog и прогрессом загрузки, секция «Обновления по воздуху (GitHub)» в Настройках.
- `scripts/publish_release.ps1`: скрипт сборки, пуша и публикации следующего релиза на GitHub.
