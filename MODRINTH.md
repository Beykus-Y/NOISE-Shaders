# NOISE Shaders 0.3.0

## Русский

Свет факела теперь окрашивает соседние блоки и дымку, даже когда сам источник остаётся за краем кадра. Обычный факел и фонарь душ можно держать одновременно. Холодные ночные тени и тёмные пещеры сохраняют контраст с тёплым светом.

В обновление вошли SSGI v2, Voxel Lighting 2.0, Volumetrics 2.0, Dynamic Hand Lighting 2.0, GTAO и контактные тени. При апскейле освещение и фильтры следуют внутреннему разрешению, а облака сохраняют собственную детализацию.

Начните с BALANCED. LOW теперь обходится без воксельной сетки. Для полного набора эффектов нужен Iris с Compute Shaders и Custom Images. Экранные отражения и непрямой свет зависят от видимой геометрии. Возможны артефакты на дальней воде и быстро движущихся объектах.

## English

Torchlight now colors nearby blocks and mist even when the source moves off screen. Carry a torch and a soul lantern together to see both colors against cool night shadows and dark caves.

This update includes SSGI v2, Voxel Lighting 2.0, Volumetrics 2.0, Dynamic Hand Lighting 2.0, GTAO and contact shadows. When upscaling, lighting and filtering follow the internal resolution while clouds retain their own level of detail.

Start with BALANCED. LOW now skips the voxel grid. The full feature set requires Iris with Compute Shaders and Custom Images. Screen-space reflections and indirect lighting depend on visible geometry. Distant water and fast-moving objects may still show artifacts.
