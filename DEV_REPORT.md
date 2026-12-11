# NOISE Shaders — Dev Report (`NOISE-Shaders_v0.2.1-dev`)

**Текущая ветка:** `dev/0.2.1` (ответвлена от `main` @ `800f12f`)  
**Статус:** Итерация 1 реализована и ожидает игрового тестирования.

---

## Восстановленный контекст

- Найден оригинальный репозиторий `Beykus-Y/NOISE-Shaders` на GitHub.
- На Modrinth последняя опубликованная версия — `0.2.0` (`01f5fee` от 2026-07-31).
- В `main` на GitHub уже присутствовали два незарелизенных коммита (`70b8688` и `800f12f` от 2026-08-14): свечение локальных источников света в тумане/волюметриках, учёт ночных теней и пространственный хеш угла PCF.
- Рабочая DEV-директория `shaderpacks\NOISE-Shaders_v0.2.1-dev` создана на базе актуального `main` без изменения оригинального `NOISE-Shaders_v0.2.0.zip`.

## Выполненные изменения (Итерация 1)

1. **Ранний `discard` в G-buffer фрагментных шейдерах**
   - `shaders/program/gbuffers_terrain.fsh`
   - `shaders/program/gbuffers_entities.fsh`
   - `shaders/program/gbuffers_block.fsh`
   - `shaders/program/gbuffers_hand.fsh`
2. **Линейный дистанционно-адаптивный AO**
   - `shaders/program/deferred.fsh` (`noiseFastLinearDepth`, линейный AO с range check и clamp под `NOISE_RENDER_SCALE`).
3. **Улучшенный Bloom без 8-точечных колец и с масштабом под 1440p**
   - `shaders/program/composite.csh`
   - `shaders/program/composite.fsh`
4. **Оптимизация дождевых колец на воде и цикла волюметриков**
   - `shaders/program/gbuffers_water.fsh`
   - `shaders/lib/noise_volumetrics.glsl`

## Проверка

- Статическая проверка баланса фигурных скобок и препроцессорных директив (`#if` / `#endif`) по всем 9 изменённым файлам пройдена без ошибок.
- Игровой запуск и замеры FPS в Minecraft ещё не проводились (ожидается тестирование пользователем).

## Следующие шаги (после или параллельно с фидбэком)

- Итерация 2: 5-tap Catmull-Rom выборка истории TAA в `composite2.csh`, улучшение PCF-теней (`noise_shadows.glsl`), выравнивание `composite1.fsh` fallback по проверке матрицы проекции.
