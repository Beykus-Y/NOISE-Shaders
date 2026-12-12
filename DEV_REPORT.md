# NOISE Shaders — Dev Report (`NOISE-Shaders_v0.3.0-dev`)

**Ветка:** `dev/0.3.0` (ответвлена от `dev/0.2.1` @ `1f05945`)  
**Контрольная точка:** `NOISE-Shaders_v0.3.0-dev` (Minecraft `26.3` Fabric, Iris `1.12.3`, Sodium `0.9.4`)  
**Контрольные сборки:** `NOISE-Shaders_v0.2.0.zip` и `NOISE-Shaders_v0.2.1-dev` не изменялись.

---

## 1. Реализованные подсистемы (`0.3.0-dev`)

- **SSGI v2 (`lib/noise_ssgi.glsl`, `deferred.csh`, `deferred1.csh`, `deferred1.fsh`):**
  - Half-res (`0.5×0.5`) трассировка непрямого диффузного освещения с `colortex1` (нормали), `colortex2` (альбедо), временной репроекцией до 12 кадров, 8-tap денойзером и 5-tap билатеральным апсемплом.
  - В `Performance Overhaul I` добавлено адаптивное сокращение числа лучей (`rayCount - 1`) при стабильной истории (`>= 6` кадров, низкое движение).
- **Voxel Lighting 2.0 (`lib/noise_voxel_lights.glsl`, `lib/noise_voxel_lpv_pass.glsl`, `shadow.vsh`, `shadowcomp*.csh`):**
  - Камероцентричная сетка `64³` (`r32ui` + 2× `rgba16f` LPV ping-pong) с поддержкой цветных источников света (факелы, фонари душ, редстоун, лава, froglight и др.), в т.ч. за пределами экрана в пределах воксельного объёма.
  - В `Performance Overhaul I` добавлен shared-memory halo-тайлинг (`10×10×6` в `8×8×4` workgroup) и пропуск `imageAtomicMax(..., 0u)` в `shadow.vsh`.
- **Volumetrics 2.0 (`lib/noise_volumetrics.glsl`, `deferred.csh`, `deferred1.csh`, `deferred1.fsh`):**
  - Half-res raymarching с Beer–Lambert экстинкцией, dual-lobe Henyey–Greenstein фазовой функцией, воксельным рассеиванием и высотным/пещерным туманом.
  - В `Performance Overhaul I` добавлены инкрементальный shadow-шаг вместо `mat4` в цикле, адаптивное число шагов (`6..volSteps`) и отсечение вне 32 м воксельной зоны.
- **Dynamic Hand Lighting 2.0 (`lib/noise_hand_light.glsl`, `deferred1.fsh`):**
  - Независимое расчётно-пространственное освещение от основной и второй руки с мировым якорением и индивидуальными цветами источников.
- **GTAO (`lib/noise_gtao.glsl`, `deferred.csh`, `deferred1.csh`, `deferred1.fsh`):**
  - Half-res горизонтное AO в view-space с временной репроекцией (до 8 кадров), `rg8` буферами (`noise_ao_img`, `noise_ao_history_img`) и объединённым с SSGI 5-tap апсемплом.
- **Contact Shadows (`deferred1.fsh`):**
  - Экранные контактные тени до 1.85 м для мелкой геометрии до добавления непрямого освещения, с пропуском крестообразной травы (`colortex1.a <= 0.88`).

---

## 2. Исправления графических артефактов (включая подтверждённые в игре)

- **Обесцвечивание факелов и регрессия туннелей (`6a12021`):** устранено подавление динамического освещения и ранний клиппинг.
- **Прямоугольные артефакты ночного неба (`8f8ab2c`):** исправлена обработка пикселей неба в Volumetrics 2.0.
- **Угловатые тени от факела в 3-м лице (`6ccf6dc`):** источник привязан к игроку в мировом пространстве, `HAND_LIGHT_SHADOWS` отключён по умолчанию — **подтверждено в игре**.
- **Двойные контуры и тёмные полосы на траве (`8c62d32`):** повышена реактивная маска травы (`0.90`) и исключена трава из `CONTACT_SHADOWS` — **подтверждено в игре**.
- **Просвечивание фона через предметы от 1-го лица (`74f96b9`, `7882423`):** в `deferred1.fsh` добавлен ранний выход для пикселей рук (`depthtex0 < depthtex2 || colortex3.a < 0.5`), т.к. `gbuffers_hand` не перезаписывает `colortex1`/`colortex2` (ожидает финального подтверждения в игре совместно с Performance Overhaul I).

---

## 3. Результаты замеров производительности и телеметрия

> [!NOTE]
> Все замеры ниже относятся к состояниям **до** `Performance Overhaul I` (`6dfd7ed`–`655f69b`) и получены на разных этапах / пресетах, поэтому не являются строгим A/B-бенчмарком.

- **До отладки Hand Lighting / Performance Overhaul I (сцена в помещении, `BALANCED`):**
  - `0.2.1-dev`: `p50 = 92 FPS` (`p98 = 57`, `p99.5 = 51`)
  - `0.3.0-dev` (SSGI v2 + Voxel Lighting 1.0): `p50 = 80 FPS` (`p98 = 61`, `p99.5 = 53`)
- **Проверка `RENDER_SCALE` (одна сцена, до Performance Overhaul I):**
  - Нативное разрешение: `44 FPS`, `p50 = 43 FPS`
  - EASU + Temporal (`RENDER_SCALE = 0.50`): `66 FPS`, `p50 = 68 FPS`
- **Телеметрия MSI Afterburner (`2560×1440`, до Performance Overhaul I):**
  - `ULTRA`: `27 FPS`, GPU `83%` (`1737 МГц`, `93 Вт`), CPU `19%` (макс. поток `42%`), VRAM `~4.1 ГБ`
  - `Custom`: `41 FPS`, GPU `43%` (`1751 МГц`, `93 Вт`), CPU `33%` (макс. поток `51%`), VRAM `~4.1 ГБ`
- **Статус `Performance Overhaul I` (`6dfd7ed`, `346ce2d`, `c390dd8`, `655f69b`):** изменения прошли статическую проверку препроцессора и баланса скобок на всех 228 файлах `shaders/`, но **не тестировались в игре и не имеют подтверждённого прироста FPS**.

---

## 4. Известные проблемы и технический долг

1. **Недозагрузка GPU (`43%` на `Custom`, `83%` на `ULTRA`):** требует проверки с профайлером (Iris `F3` / GPU profiler); потенциальные причины — последовательные `glMemoryBarrier` (`shadowcomp..shadowcomp3`, `deferred.csh -> deferred1.csh -> deferred1.fsh`), давление на регистры и дивергенция в `deferred.csh`, `glGenerateMipmap` для `colortex5`, лишний проход копирования в `composite1.fsh` на пути `AA_MODE == 2` и накладные расходы draw-calls shadow pass.
2. **Фиксированное half-res масштабирование compute:** `deferred.csh`, `deferred1.csh`, `composite.csh` работают в `0.5×0.5` от разрешения дисплея и не масштабируются от `NOISE_RENDER_SCALE`.
3. **Горизонтальные полосы на дальней поверхности воды** (отмечены с `0.2.0`): отложено до этапа **Water & SSR 2.0**.
4. **Просвечивание предметов в руках (`7882423`):** исправление внесено в `deferred1.fsh`, ожидает подтверждения в игре.
5. **Ограничения вокселизации `shadow.vsh`:** геометрия вне shadow frustum / отсечённая Sodium зависит от охвата shadow pass; на краях 64³ объёма возможен мягкий переход к vanilla lightmap fallback (`30%`).
