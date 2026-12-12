## English

NOISE Shaders 0.3.0 brings colored light into caves, mist and nearby surfaces while keeping the cool shadows and warm torchlight of 0.2.0.

- **SSGI v2 and Color Bleeding** transfer color between visible surfaces. **Voxel Lighting 2.0** carries light from nearby sources even when they leave the frame.
- **Volumetrics 2.0** adds colored light to fog and shafts of light. **Dynamic Hand Lighting 2.0** handles both hands independently in first and third person.
- **GTAO and Contact Shadows** add depth around small details. Fixes address foliage shimmer, night skies and trails behind held items.
- **Performance Overhaul I and II** reduce repeated work. SSGI, GTAO, volumetric lighting, their filters and half-resolution Bloom now follow the internal resolution. Clouds keep their own resolution.
- **TAA and upscaling** reject stale history more reliably. Start with **BALANCED** for everyday play. **LOW** now skips voxel lighting to reduce GPU work.

Tested on Minecraft 26.3 Fabric with Iris 1.12.3, Sodium 0.9.4, Ryzen 7 5700X, Radeon RX 5600 XT 6 GB and 32 GB RAM. Full lighting requires Iris Compute Shaders and Custom Images. Gameplay on NVIDIA, Intel and OptiFine remains unverified.

## Русский

В NOISE Shaders 0.3.0 цветной свет распространяется по пещерам, окрашивает туман и соседние поверхности. Холодные тени и тёплый свет факелов сохраняют характер версии 0.2.0.

- **SSGI v2 и Color Bleeding** передают цвет между видимыми поверхностями. **Voxel Lighting 2.0** сохраняет свет ближайших источников, когда они уходят за край кадра.
- **Volumetrics 2.0** добавляет цветное рассеивание в тумане и объёмные лучи. **Dynamic Hand Lighting 2.0** независимо учитывает обе руки при игре от первого и третьего лица.
- **GTAO и контактные тени** подчёркивают мелкие детали. Исправлен ряд артефактов растительности, ночного неба и шлейфов за предметами.
- **Performance Overhaul I и II** сокращают повторные вычисления. SSGI, GTAO, объёмный свет, их фильтры и половинный Bloom теперь следуют внутреннему разрешению. Облака сохраняют собственную детализацию.
- **TAA и апскейлинг** точнее отбрасывают устаревшие данные предыдущих кадров. Для повседневной игры рекомендуем **BALANCED**. В **LOW** по умолчанию отключено воксельное освещение для снижения нагрузки на GPU.

Игровая проверка прошла на Minecraft 26.3 Fabric с Iris 1.12.3, Sodium 0.9.4, Ryzen 7 5700X, Radeon RX 5600 XT 6 ГБ и 32 ГБ RAM. Для полного освещения нужны Compute Shaders и Custom Images в Iris. Игровая совместимость с NVIDIA, Intel и OptiFine не подтверждена.
