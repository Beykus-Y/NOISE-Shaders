# NOISE Shaders — Dev Report (`NOISE-Shaders_v0.3.0-dev`)

**Текущая ветка:** `dev/0.3.0` (ответвлена от `dev/0.2.1` @ `1f05945`)  
**Статус:** Milestone 1 (SSGI) реализован и готов к игровому тестированию.  
**Контрольные сборки:** `NOISE-Shaders_v0.2.0.zip` и `NOISE-Shaders_v0.2.1-dev` не изменялись.

---

## Архитектура SSGI (`0.3.0-dev`)

1. **G-Buffer экспорт (`colortex1`, `colortex2`)**
   - `colortex1` (`RGBA8`): мировая нормаль (`rgb = n * 0.5 + 0.5`), маска валидной поверхности (`a = 1.0` для геометрии, `0.0` для неба).
   - `colortex2` (`RGBA8`): непросвеченное альбедо поверхности для физически корректного color bleeding (`indirectRadiance * albedo`).
   - Отключён blending для `colortex1` и `colortex2` в `shaders.properties`.

2. **Полуразмерный SSGI Compute + Временная репроекция (`deferred.csh`)**
   - `noiseTraceSsgi` (`lib/noise_ssgi.glsl`): 2 / 4 / 6 лучей × 8 / 12 / 16 шагов (14–28 м) в зависимости от `SSGI` (1/2/3), с косинус-взвешенной полусферой, R2/IGN-дизерингом и backface rejection (`dot(hitViewNormal, rayDir) > 0.35`).
   - Временное накопление до 12 кадров с проверкой disocclusion по `noise_ssgi_depth_sampler`.

3. **Пространственный денойзер и апсемпл (`deferred1.csh`, `deferred.fsh`)**
   - `deferred1.csh`: 8-соседний bilateral фильтр (по нормалям `pow(..., 8.0)` и линейной глубине) сохраняет стабилизированный результат в `noise_ssgi_history_img` и текущую глубину в `noise_ssgi_depth_img`.
   - `deferred.fsh`: 5-tap depth-aware + normal-aware upsample с интеграцией до тумана, волюметриков и `colortex5` (чтобы вода отражала уже освещённую SSGI сцену).

4. **Бюджет VRAM на 2560×1440:** ~47.9 МБ дополнительно (`colortex1` + `colortex2` + 3 half-res custom images).

## Проверка

- Статическая проверка баланса скобок, препроцессора (`#if`/`#endif`), существования всех `#include` и обёрток измерений (`world0`, `world-1`, `world1`) для `deferred1.csh` пройдена без ошибок.
- Игровое тестирование и замеры FPS в Minecraft ожидаются.

## Известные наблюдения для следующих этапов

- **Горизонтальные полосы на дальней поверхности воды** (отмечены в 0.2.0 и 0.2.1-dev): запланировано исследование и исправление в этапе **Water & Reflections Overhaul** (после тестирования SSGI).
- Далее по плану: Colored Block Lighting, GTAO/Contact Shadows, Water & Reflections Overhaul.
