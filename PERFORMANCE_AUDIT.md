# NOISE Shaders 0.3.0 — Performance Audit & Optimization Plan

**Базовая ревизия (Checkpoint):** `7882423` (`dev/0.3.0`)  
**Целевое разрешение анализа:** `2560×1440` (3 686 400 пикселей; half-res `1280×720` = 921 600 пикселей)  
**Совместимость:** универсальный конвейер для AMD, NVIDIA и Intel (Iris `1.12.3+` / OpenGL 4.3+ compute + custom images, с сохранением fragment fallback).

> [!NOTE]
> Оценки пропускной способности и вычислений в этом документе основаны на статическом аудите шейдеров и форматов буферов. Они не являются замерами GPU-профилировщика и будут сопоставлены с реальными A/B-замерами в игре после реализации.

---

## 1. Карта стадий рендеринга

### Затраты, НЕ зависящие от `RENDER_SCALE` (или зависящие от мира/теней/half-res)
| Стадия | Разрешение / Сетка | Потоки | Ключевые выборки и операции | Зависимости |
|---|---|---|---|---|
| `shadow.vsh` / `shadow.fsh` | `shadowMapResolution` (2048² на BALANCED) | Вершины + фрагменты теней | `imageAtomicMax` в `64³` `r32ui` (даже для `0u` листвы/травы) | — |
| `shadowcomp.csh` .. `shadowcomp3.csh` | `64×64×64` (4 прохода) | 262 144 × 4 = 1 048 576 | 6 глобальных 3D `texelFetch` + 1 `noise_voxel_geo_sampler` на поток в каждом проходе | `shadow.vsh` |
| `deferred.csh` | `0.5 × 0.5` дисплея (`1280×720`) | 921 600 | Облака + SSGI (2–4 луча × 8–14 шагов) + Volumetrics 2.0 (16–32 шага, `mat4` в цикле) + GTAO (12 горизонт-шагов). Повторное чтение `depthtex1`, `colortex1`, `noise_ssgi_depth_sampler` и 3× репроекция | `gbuffers_*` |
| `deferred1.csh` | `0.5 × 0.5` дисплея (`1280×720`) | 921 600 | 3 раздельных 8-соседних билатеральных цикла (24 чтения `depthtex1`, 16 чтений `colortex1`, 24 `exp()`) | `deferred.csh` |
| `composite.csh` | `0.5 × 0.5` дисплея (`1280×720`) | 921 600 | Half-res Bloom (13 выборок `colortex0`) | `composite.fsh` / `gbuffers_water` |

### Затраты, ЗАВИСЯЩИЕ от `RENDER_SCALE` (и полноразмерные проходы)
| Стадия | Разрешение | Потоки (100% / 50%) | Ключевые выборки и операции | Зависимости |
|---|---|---|---|---|
| `gbuffers_*` (terrain, entities, hand, water) | `1.0 × RENDER_SCALE` | 3.69M / 0.92M | Shadow PCF (до 12–32 выборок на BALANCED/ULTRA), нормали, альбедо | `shadow` |
| `deferred1.fsh` | `1.0 × RENDER_SCALE` | 3.69M / 0.92M | 5× чтение `colortex1`, 3× чтение `colortex2`, 3× 5-tap апсемпл (`depthtex1` × 15, `colortex1` × 10), `HAND_LIGHT`, `CONTACT_SHADOWS`, туман | `deferred1.csh`, `shadowcomp3` |
| `composite.fsh` | `1.0 × RENDER_SCALE` | 3.69M / 0.92M | Тональная компрессия, подводный туман, добавление Bloom | `deferred1.fsh`, `gbuffers_water`, `composite.csh` |
| `composite1.fsh` | `1.0 × RENDER_SCALE` | 3.69M / 0.92M | Пропуск `colortex0 -> colortex7` (или FXAA / fallback TAA) | `composite.fsh` |
| `composite2.csh` | `1.0 × RENDER_SCALE` | 3.69M / 0.92M | Temporal Resolve: Catmull-Rom (5 tap) + 4-tap neighborhood + `colortex3`/`depthtex1` (выполняется даже при `!validHistory`) | `composite1.fsh` |
| `composite2.fsh` | `1.0` дисплея (`2560×1440`) | 3.69M | EASU (при `UPSCALE_MODE=1 && UPSCALE_QUALITY=1` + 4 доп. выборки для истории) + запись `noise_tsr_depth_img` | `composite2.csh` |
| `final.fsh` | `1.0` дисплея (`2560×1440`) | 3.69M | RCAS / FXAA / `texelFetch` | `composite2.fsh` |

---

## 2. Аудит видеопамяти (`2560×1440`)

- **`colortex0..7`:** `colortex0,5,6,7` (`RGBA16F`, 4×29.49 MB) + `colortex1,2,3` (`RGBA8`, 3×14.75 MB) + `colortex4` (`R8`, 3.69 MB) = **~165.9 MB**.
- **Custom Images:** `noise_fsr_img` (29.49 MB) + `noise_tsr_depth_img` (14.75 MB) + 5× half-res `RGBA16F` (`cloud`, `bloom`, `ssgi`, `ssgi_history`, `vol`, `vol_history` -> 6×7.37 = 44.24 MB) + `noise_ssgi_depth_img` (`R32F`, 3.69 MB) + 2× half-res `RG16F` (`ao`, `ao_history` -> 7.37 MB) + 3× `64³` (`r32ui` 1.05 MB + 2× `rgba16f` 4.19 MB) = **~104.8 MB**.
- **Итого активные буферы:** **~270.7 MB** (без учёта `depthtex0..2` и `shadowtex0..1`).

---

## 3. План оптимизаций (Таблица аудита)

| № | Подсистема | Обнаруженное узкое место | Реализованное изменение | Теоретическая экономия | Возможный компромисс | Статус тестирования |
|---|---|---|---|---|---|---|
| 1 | **Voxel Lighting 2.0** (`shadowcomp*.csh`, `shadow.vsh`) | 4 прохода `64³` с 6 глобальными 3D-чтениями на поток; `VOXEL_LIGHTING=1` всё равно гоняет все 4 прохода; `shadow.vsh` делает `imageAtomicMax(..., 0u)` для листвы/травы | Shared-memory 3D halo-тайл (`8×8×4` workgroup → `10×10×6` `shared vec3`) для сокращения глобальных 3D-чтений; 2 прохода для `VOXEL_LIGHTING=1` (Low); пропуск `imageAtomicMax` при `(lightBits \| opacityBit) == 0u` | ~2.5–3× меньше глобальных 3D-выборок; -50% LPV-проходов на Low; устранение лишних атомиков на растительности | На `VOXEL_LIGHTING=1` радиус LPV-распространения уменьшается с 4 до 2 шагов (на `BALANCED`/`HIGH`/`ULTRA` — без изменений) | Ожидает игрового теста |
| 2 | **Unified Screen-Space Compute** (`deferred.csh`, `deferred1.csh`) | 3× дублирование выборок `depthtex1`, `colortex1`, `noise_ssgi_depth_sampler`, репроекции и `viewPos` в `deferred.csh`; 3 раздельных 8-tap цикла в `deferred1.csh` (24 depth + 16 normal) | Единая загрузка G-buffer, `viewPos`, `viewNormal` и единая временная репроекция в `deferred.csh`; слияние 3 денойзеров в один общий 8-tap цикл в `deferred1.csh` | ~60–65% сокращение выборок и матричной математики в `deferred.csh` и `deferred1.csh` | Нет (идентичные веса и фильтры) | Ожидает игрового теста |
| 3 | **Adaptive Rendering** (`noise_ssgi.glsl`, `noise_volumetrics.glsl`) | SSGI всегда пускает все `rayCount` лучей; Volumetrics 2.0 делает `mat4 * vec4` на каждом шаге и всегда идёт 16–32 шага даже в пещерах | Адаптивное число лучей SSGI (`rayCount - 1` при стабильной истории ≥6 кадров); инкрементальный shadow-координатный шаг в Volumetrics 2.0 вместо `mat4` в цикле + адаптивное число шагов по `rayLength` и ранний пропуск вне `64³` воксельной зоны | -25–33% лучей SSGI на стабильных кадрах; -40–60% шагов Volumetrics в помещениях/пещерах | Минимальный (стабильная история компенсирует 1 луч; в пещерах шаг тумана остаётся плотным) | Ожидает игрового теста |
| 4 | **Memory & Bandwidth** (`shaders.properties`, `deferred1.fsh`) | `noise_ao_img`/`noise_ao_history_img` используют `rg16f` для [0..1] данных; `deferred1.fsh` читает `colortex1` 5 раз и `colortex2` 3 раза; `GTAO` и `SSGI` апсемплятся раздельно | Перевод `noise_ao_*` на `rg8`; единое чтение `colortex1` и `colortex2` в `deferred1.fsh`; совместный 5-tap depth+normal апсемпл для `GTAO` и `SSGI` | -50% VRAM/трафика GTAO-буферов; -60% G-buffer выборок в полноэкранном `deferred1.fsh` | 8-бит квантование GTAO (256 градаций, незаметно после денойза) | Ожидает игрового теста |
| 5 | **Temporal Upscaling 2.0** (`composite2.csh`, `composite2.fsh`) | `composite2.csh` выполняет 5-tap Catmull-Rom, 4-tap neighborhood и чтения `colortex3`/`depthtex1` даже при `!validHistory` | Пропуск выборки истории и neighborhood-проверки при `!validHistory` (disocclusion / первый кадр / телепорт) | Экономия ~12 выборок на деокклюдированных пикселях и при смене сцены | Нет (математически эквивалентно, т.к. вес истории = 0) | Ожидает игрового теста |
| 6 | **Shadow & Cloud Pre-tests** (`deferred.csh`, `gbuffers_terrain/block/entities.fsh`) | `noiseCloudPixelCanSeeSky` делает 16 выборок `depthtex1`; `noiseSunShadow` запускает до 32 PCF-выборок на дневных гранях, отвёрнутых от солнца | 5-tap halo-проверка неба (центр + 4 угла); пропуск `noiseSunShadow` при `daylight >= 0.999 && dot(N, L) <= 0.0` | -3.2× выборок в проверке облаков; ~40% меньше вызовов `noiseSunShadow` днём | Нет (в `noiseDirectionalLightColored` вклад `sunShadow` при `dot(N, L) <= 0` днём равен 0) | Ожидает игрового теста |
| 7 | **Performance Profiles** (`shaders.properties`) | Балансировка профилей после оптимизаций | Актуализация параметров `LOW`–`ULTRA` (прозрачное распределение ресурсов без скрытого отключения эффектов) | Сбалансированный профильный рост | Явное описание изменений профилей | Ожидает игрового теста |

---

## 3a. Телеметрия MSI Afterburner (до `Performance Overhaul I`)

- **`ULTRA` (`2560×1440`):** `27 FPS`, GPU `83%` (`1737 МГц`, `93 Вт`), CPU `19%` (макс. поток `42%`), VRAM `~4.1 ГБ`.
- **`Custom` (`2560×1440`):** `41 FPS`, GPU `43%` (`1751 МГц`, `93 Вт`), CPU `33%` (макс. поток `51%`), VRAM `~4.1 ГБ`.

Наблюдаемая недозагрузка GPU (особенно `43%` на `Custom`) может быть связана с совокупностью факторов, требующих подтверждения GPU/CPU-профайлером: последовательными `glMemoryBarrier` (`shadowcomp..shadowcomp3`, `deferred.csh -> deferred1.csh -> deferred1.fsh`), давлением на регистры/дивергенцией в `deferred.csh`, ежекадровым `glGenerateMipmap(colortex5)`, проходом копирования `composite1.fsh` на пути `AA_MODE == 2` и накладными расходами draw-calls в shadow pass.

---

## 4. Сценарии A/B-тестирования (для проверки в игре)

Для корректного сравнения `7882423` vs оптимизированной сборки используйте **одинаковые** настройки:
- Разрешение: `2560×1440`, профиль `BALANCED` (`RENDER_SCALE = 1.00`) и `BALANCED` с `RENDER_SCALE = 0.50` + `UPSCALE_MODE = 1`.
- **Сцена A (Открытая местность с лесом/водой, день):** проверка SSGI + GTAO + Contact Shadows + Volumetrics 2.0 + Clouds.
- **Сцена B (Пещера / помещение с 3–4 разноцветными источниками Voxel Lighting + факел в руке):** проверка LPV + адаптивных волюметриков + Hand Lighting 2.0.
- **Сцена C (Быстрое вращение камеры / бег вдоль листвы и воды):** проверка Temporal Upscaling 2.0, disocclusion и стабильности FPS (`p50`, `p98`, `p99.5`).
