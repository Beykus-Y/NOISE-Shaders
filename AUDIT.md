# NOISE Shaders — Technical Audit (`v0.2.1-dev`)

Дата аудита: 2026-12-11  
Базовое состояние: `Beykus-Y/NOISE-Shaders` (`main` @ `800f12f`, два коммита после релиза `v0.2.0` на Modrinth).  
Целевое окружение: Minecraft 26.3 (Fabric), Iris `1.12.3+mc26.3`, Sodium `0.9.4+mc26.3`, AMD Radeon RX 5600 XT (RDNA 1, 6 GB VRAM), 2560×1440.

---

## 1. Архитектура рендеринга и последовательность проходов

Шейдерпак использует гибридную forward + deferred/post-processing архитектуру с поддержкой раздельных измерений (`world0` Overworld, `world-1` Nether, `world1` End) и двумя путями выполнения (Iris Compute + Custom Images и совместимый fragment fallback для OptiFine):

1. **Shadow Pass (`shadow.vsh` / `shadow.fsh`)**
   - Рендерится с радиальным warp'ом (`noiseWarpShadowPosition` в `noise_shadow_space.glsl`) и сжатием глубины `NOISE_SHADOW_DEPTH_SCALE = 0.20`.
   - Использует `shadowtex0` (все кастеры), `shadowtex1` (только непрозрачные) и `shadowcolor0` (`RGBA8`, цветное пропускание через прозрачные блоки).
   - В Nether (`NETHER`) теневой проход отключается (`gl_Position = vec4(2.0, 2.0, 2.0, 1.0)` + `discard`).

2. **Opaque G-Buffers (`gbuffers_terrain`, `gbuffers_entities`, `gbuffers_block`, `gbuffers_hand`, `gbuffers_skybasic`, `gbuffers_skytextured`, `gbuffers_textured*`, `gbuffers_basic`)**
   - Вычисляют прямое освещение на этапе растеризации: lightmap, held lighting (`noiseHeldLighting`), направленный свет (`noiseDirectionalLightColored`), PCF-тени (`noiseSunShadow`), пещерное затемнение (`CAVE_BRIGHTNESS`), намокание в дождь и эмиссию пещерных материалов (`noiseCaveMaterialEmission`).
   - Записывают в `colortex0` (`RGBA16F` — HDR-сцена) и `colortex3` (`RGBA8` — `R`: reactive/penumbra mask, `G`: skylight `lmcoord.y`, `B`: blocklight `lmcoord.x`).
   - При `UPSCALE_MODE == 1` на Iris вершины масштабируются в левый нижний угол viewport (`noiseTransformScenePosition`).

3. **Deferred Cloud Compute (`deferred.csh`)** *(только Iris, `CLOUD_QUALITY > 0`, `CLOUD_RESOLUTION == 0`, Overworld)*
   - Половинный dispatch (`0.5 × 0.5`), записывает premultiplied-alpha облака в `noise_cloud_img` (`RGBA16F`).
   - Пропускает пиксели, закрытые геометрией (проверка 4×4 окна в `depthtex1`).

4. **Deferred Pass (`deferred.fsh`)**
   - Читает `colortex0`, `depthtex1`, `colortex3`.
   - Для неба (`depth >= 1.0`): композитинг облаков (tent-реконструкция из `noise_cloud_sampler` или inline raymarch) и, при `VOLUMETRICS == 2`, полный raymarch.
   - Для геометрии: depth-only AO (`AO == 1`), дистанционный/высотный/пещерный туман (`FOG_QUALITY`), аналитическое рассеивание + локальное свечение от block light (`VOLUMETRICS == 1`) или 32-шаговый raymarch (`VOLUMETRICS == 2`).
   - Пишет в `colortex0` и `colortex5` (`RGBA16F`, где `.rgb` — замороженная непрозрачная сцена для SSR воды, `.a` — `log2(luminance)` для автоэкспозиции).

5. **Transparent & Weather G-Buffers (`gbuffers_water`, `gbuffers_hand_water`, `gbuffers_weather`, `gbuffers_clouds`)**
   - `gbuffers_water.fsh`: волны, дождевые кольца (`rainRippleSlope`), Beer-поглощение по глубине (`depthtex1`), небесные/облачные отражения и SSR по `colortex5` + `depthtex1`.
   - `gbuffers_weather.fsh`: процедурные дождевые струи, завязанные на мировые координаты и локальный свет.

6. **Bloom Compute (`composite.csh`)** *(Iris, `BLOOM == 1 && BLOOM_RESOLUTION == 0`)*
   - Половинный dispatch (`0.5 × 0.5`), пишет в `noise_bloom_img` (`RGBA16F`).

7. **Composite Pass (`composite.vsh` / `composite.fsh`)**
   - В `composite.vsh` (1 раз на вершину полноэкранного квада): замер `log2(luminance)` по mip-пирамиде `colortex5.a` (`colortex5MipmapEnabled = true`), гибридная EV-адаптация (`noiseAdaptExposure`) с историей в 2 текселях `colortex4`.
   - В `composite.fsh`: цветокоррекция (Overworld/Nether/End), подводное/лавовое поглощение (`isEyeInWater`), `noiseFilmic(finalColor * sceneExposure)`, сложение bloom, ночная/опциональная виньетка. Вывод в `colortex0` (`[0, 1]`, exposure передаётся в `.a`).

8. **Post / AA / Upscale Chain (`composite1.fsh` → `composite2.csh` → `composite2.fsh` → `final.fsh`)**
   - `composite1.fsh`: в Iris compute-пути фактически пробрасывает `colortex0` в `colortex7` (и сохраняет `sceneExposure` в `(0,0).a`); в OptiFine/fallback выполняет FXAA или fragment TAA.
   - `composite2.csh`: TAA-резолв в `noise_fsr_img` (`RGBA16F`) в разрешении `NOISE_RENDER_SCALE` с репроекцией, depth-aware 4-tap clamping и реактивными масками (`colortex3.r`).
   - `composite2.fsh`: апскейл до разрешения экрана (`noiseEasu` / `noiseFastUpscale` / `texelFetch`), сохранение истории в `colortex6` (`RGBA16F`), запись глубины в `noise_tsr_depth_img` (`R32F`) и метаданных экспозиции в `colortex4` (`R8`).
   - `final.fsh`: `noiseRcas` (при `UPSCALE_MODE == 1`) или `noiseFxaaFullResolution` (при `AA_MODE == 1 && UPSCALE_MODE == 1`) или прямой вывод.

---

## 2. Конфигурация буферов и оценка VRAM (2560×1440)

| Буфер | Формат | Разрешение | Назначение |
|---|---|---|---|
| `colortex0` | `RGBA16F` | 100% | Основной цвет сцены |
| `colortex3` | `RGBA8` | 100% | `R`: reactive/penumbra, `G`: skylight, `B`: blocklight |
| `colortex4` | `R8` | 100% | История TAA (fallback) + 2 текселя истории экспозиции |
| `colortex5` | `RGBA16F` | 100% (+mips) | Замороженная непрозрачная сцена (SSR) + `log2(luma)` |
| `colortex6` | `RGBA16F` | 100% | Постоянная история TAA |
| `colortex7` | `RGBA16F` | 100% | Промежуточный буфер для `composite2` |
| `noise_fsr_img` | `RGBA16F` | 100% | Результат compute TAA до апскейла |
| `noise_tsr_depth_img` | `R32F` | 100% | Полноразмерная глубина прошлого кадра |
| `noise_cloud_img` | `RGBA16F` | 50% | Полуразмерный буфер облаков |
| `noise_bloom_img` | `RGBA16F` | 50% | Полуразмерный буфер bloom |
| `shadowcolor0` | `RGBA8` | `shadowMapResolution` | Цвет прозрачных теней |

Суммарный объём color/custom-буферов при 2560×1440 укладывается примерно в ~150–180 МБ (с учётом mipmap `colortex5` и depth/shadow), что комфортно для 6 ГБ VRAM на RX 5600 XT.

---

## 3. Выявленные проблемы, узкие места и возможности улучшения

### Критические / Высокий приоритет

1. **Нелинейный depth-only AO в `deferred.fsh` (`AO == 1`)**
   - Сейчас сравнивается сырая нелинейная глубина `depth - sampleDepth` с фиксированными порогами `smoothstep(0.0002, 0.006, ...)` и фиксированным отступом `pixel * 2.0`.
   - **Проблемы**:
     - Вблизи камеры на пологих поверхностях появляются ложные тёмные полосы (self-occlusion).
     - На дистанции >25–30 блоков нелинейная глубина сжимается к `1.0`, и AO полностью пропадает.
     - При `RENDER_SCALE < 1.0` отступ `texcoord + direction * pixel * 2.0` у верхнего/правого края активного viewport не зажимается, что может читать мусор за пределами `NOISE_RENDER_SCALE`.

2. **Поздний `discard` в G-buffer фрагментных шейдерах**
   - В `gbuffers_terrain.fsh`, `gbuffers_entities.fsh`, `gbuffers_block.fsh`, `gbuffers_hand.fsh` проверка `if (color.a < alphaTestRef) discard;` выполняется *после* выборки `lightmap`, расчёта `noiseHeldLighting`, `noiseApplyLightmap` и двух `sin()` для мерцания.
   - На листве, траве, папоротниках и цветах (высокий overdraw) GPU выполняет лишнюю ALU/текстурную работу перед отбрасыванием пикселя.

3. **Артефакты разреженного 8-tap Bloom в `composite.csh` / `composite.fsh`**
   - `wideBlur` использует 8 точечных выборок на фиксированном радиусе `7.0` пикселей. На 2560×1440 вокруг ярких точечных источников (факелы, руды, блики) это формирует заметное дискретное «кольцо» из 8 отпечатков и даёт меньший относительный радиус, чем на 1080p.

4. **Избыточные вычисления в `gbuffers_water.fsh` и `noise_volumetrics.glsl`**
   - В `gbuffers_water.fsh` функция `rainRippleSlope` (3×3 цикл по ячейкам с `fwidth` и хешами) вызывается для всех пикселей воды под дождём на любой дистанции, хотя дальше ~25 блоков кольца субпиксельные и неразличимы.
   - В `noise_volumetrics.glsl` функция `noiseVolumetricShadow` вызывает `textureSize(shadowMapAll, 0)` внутри 32-шагового цикла на каждом шаге.

### Средний приоритет (следующие итерации)

5. **Билинейное размытие истории в `composite2.csh` (TAA)**
   - Чтение истории `texture(colortex6, safeHistoryUv)` обычным билинейным фильтром при медленном движении камеры слегка мылит мелкие детали листвы и текстур. Замена на 5-tap Catmull-Rom выборку (с сохранением depth-aware neighborhood clamping) заметно повысит чёткость без потери стабильности.

6. **Производительность `VOLUMETRICS == 2` (`ULTRA`) на 1440p**
   - 32 шага в полном разрешении с shadow-сэмплом и cloud-пробой на каждом 2-м шаге — главный потребитель GPU на профиле `ULTRA`. Возможна оптимизация (например, адаптивный ранний выход / кэширование / опциональный half-res или temporal-интерливинг).

7. **Повторное вычисление `noiseSunShadow` и теневая нагрузка**
   - Мягкие тени считаются на каждый фрагмент в forward-проходах. При высоком `SHADOW_SAMPLES` (16–32) это основная нагрузка на текстурные блоки RDNA 1; в будущем полезно рассмотреть оптимизацию pre-test'а и более мягкий/качественный PCF.

8. **Модульность и тестируемость**
   - В `gbuffers_terrain.fsh`, `gbuffers_entities.fsh`, `gbuffers_block.fsh` много дублирующегося кода расчёта cave isolation, penumbra mask и lightmap. Постепенная унификация общих helper-ов упростит поддержку.
