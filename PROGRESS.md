# GlassPlay — Текущий статус (v1.0.3+4)

## Постоянное правило релизов
- Любое изменение кода в конце работы обязательно оформляется новым OTA-релизом в `https://github.com/N11VEN/glassplay/releases` с повышенной версией в `pubspec.yaml` и прикреплённым `glassplay-vX.Y.Z-arm64.apk`.

## Актуальный релиз и проверки
- GitHub: `https://github.com/N11VEN/glassplay`
- Релиз: `https://github.com/N11VEN/glassplay/releases/tag/v1.0.3` (`glassplay-v1.0.3-arm64.apk`, `68.6MB`)
- `flutter test`: `00:00 +10: All tests passed!`
- `flutter analyze`: 0 errors, 0 warnings (`12 issues found`, только info hints).

## Новое в v1.0.3+4
1. **Автоподбор RAM-буфера и лимита дискового кэша под устройство**:
   - `MainActivity.kt` (`getDeviceCapabilities`): чтение общего и доступного объёма ОЗУ (`ActivityManager.MemoryInfo`), флага `isLowRamDevice`, свободного места во внутреннем хранилище (`StatFs`) и типа устройства (`isTv`).
   - `lib/core/services/platform_service.dart` (`computeRecommendedCache`): автоматический расчёт безопасных лимитов (`32–256 МБ` RAM, `512 МБ–8 ГБ` диска) с учётом Android TV и доступной памяти.
   - `lib/core/theme/glass_theme.dart` и `lib/main.dart`: настройка `autoCacheSizing` (включена по умолчанию) и автоматическое применение лимитов до инициализации Rust-движка.
   - `lib/ui/screens/settings_screen.dart`: переключатель «Автоподбор по устройству» с отображением характеристик железа и рекомендаций; при ручном сдвиге слайдеров автоподбор отключается автоматически.
