# Bitácora Técnica y Lecciones Aprendidas — LidarForge

Registro de todos los tropiezos reales encontrados al diseñar, compilar y probar **LidarForge** desde **Windows** hacia **iOS (iPhone 12 Pro Max)** usando **XcodeGen + GitHub Actions**, junto con su causa raíz y solución definitiva para no volver a atorarnos en las Fases 2 y 3.

---

## Resumen Ejecutivo

| # | Área | Síntoma / Tropiezo | Solución definitiva |
|---|------|--------------------|---------------------|
| 1 | ARKit | `ARMeshAnchor.extent` no existe y `CACurrentMediaTime()` requiere `QuartzCore` | Muestreo estrided sobre `anchor.geometry.vertices` + `Date().timeIntervalSinceReferenceDate` |
| 2 | ModelIO | `MDLPhysicallyBasedScatteringFunction` no existe | Usar el nombre real del SDK: `MDLPhysicallyPlausibleScatteringFunction` |
| 3 | Swift / CoreVideo | `UnsafeMutablePointer<UInt8>` vs `UnsafePointer<UInt8>` | Envolver explícitamente con `UnsafePointer(...)` |
| 4 | Memoria ARM64 | Stride de 12 bytes (`ARGeometrySource`) vs 16 bytes (`SIMD3<Float>`) | Leer con `loadUnaligned(fromByteOffset: 0/4/8, as: Float.self)` y usar `PackedVertex` (24 bytes) |
| 5 | Swift Enums | `@unknown default:` rechazado por casos conocidos faltantes | Manejar `.invalid` explícitamente y usar `default:` en `Feedback` |
| 6 | Exportación USDZ | `MDLAsset.canExportFileExtension("usdz")` devolvió `false` | Fallback con `SCNScene(mdlAsset:).write(to:)` + guardado OBJ-first |
| 7 | RealityKit / Simulador | `ObjectCaptureSession` / `PhotogrammetrySession` no compilan en Simulador | Aislar con `#if !targetEnvironment(simulator)` |
| 8 | Logs CI/CD | Descarga de logs de GitHub Actions devuelve `403 Forbidden` sin token | Paso `if: failure()` que emite `::error file=...,line=...::...` en anotaciones públicas |
| 9 | Runners GitHub | `macos-latest` (`arm64`) saturado + `brew install xcodegen` de 8 min | Usar `macos-15-intel`, `HOMEBREW_NO_AUTO_UPDATE=1` (7 seg), `concurrency` y `timeout-minutes` |
| 10 | Tests SDET | Simulador iOS colgado >10 min en VM Intel sin GPU | Test host ligero + suite core nativa en macOS (`LidarForgeCoreTests`) |
| 11 | Homebrew Intel | `brew install xcodegen` tardó ~6m30s compilando desde fuente | Mantener `HOMEBREW_NO_AUTO_UPDATE=1` y vigilar migración a `macos-15` (`arm64`) antes de 2027 |
| 12 | LiDAR sin color | Solo muestreaba último `ARFrame` y `USDZ` ignoraba colores por vértice | `ColorKeyframeBuffer` 360° (60 keyframes + filtro profundidad) + `SCNGeometry` con `.color` |
| 13 | Visor 3D raro | Malla abierta de un solo lado, cámara sin encuadre y filtro de 4m cortando atrás | `isDoubleSided = true`, cámara auto-encuadrada en `Model3DViewer` y filtro 4m apagado por defecto |
| 14 | Object Capture crash | Doble toque / `beginNewScanPassAfterFlip()` en objeto no volteable + pico RAM | Guards en `activeSession.state`, chequeo `.objectNotFlippable`, scope RAM y `AppLogger` |

---

## Detalle Quirúrgico de Cada Tropiezo

### 1. `ARMeshAnchor.extent` inexistente y dependencia de `QuartzCore`
- **Qué pasó:** El primer build en macOS falló en `LiDARSessionController.swift`.
- **Por qué pasó:** `ARPlaneAnchor` tiene `.extent`, pero `ARMeshAnchor` no expone esa propiedad; además `CACurrentMediaTime()` exige `import QuartzCore`.
- **Cómo se resolvió:** En [LiDARSessionController.swift](Sources/Capture/LiDARSessionController.swift), reemplazamos `CACurrentMediaTime()` por `Date().timeIntervalSinceReferenceDate` y calculamos los límites muestreando vértices reales de `anchor.geometry.vertices` (1 de cada `max(1, vCount / 24)` transformados por `anchor.transform`).
- **Regla para el futuro:** No asumir propiedades entre subclases de `ARAnchor` sin verificar la firma exacta en Apple Docs.

---

### 2. Nombre incorrecto en ModelIO: `MDLPhysicallyBasedScatteringFunction`
- **Qué pasó:** Fallo de compilación en `MeshExporter.swift` (`cannot find 'MDLPhysicallyBasedScatteringFunction' in scope`).
- **Por qué pasó:** Aunque el concepto se llama PBR (*Physically Based Rendering*), Apple nombró la clase **`MDLPhysicallyPlausibleScatteringFunction`**. Además, su propiedad `baseColor` ya trae `.semantic = .baseColor` por defecto y no tiene método `setSemantic(_:)`.
- **Cómo se resolvió:** Cambiamos a `MDLPhysicallyPlausibleScatteringFunction()` en [MeshExporter.swift](Sources/Export/MeshExporter.swift).
- **Regla para el futuro:** Verificar nombres exactos de clases de `ModelIO` antes de hacer push cuando se compila en la nube.

---

### 3. Punteros `UnsafeMutablePointer<UInt8>` vs `UnsafePointer<UInt8>` en `CVPixelBuffer`
- **Qué pasó:** En Run #5, Xcode reportó:
  `Sources/Models/MeshData.swift:411/413: cannot assign value of type 'UnsafeMutablePointer<UInt8>' to type 'UnsafePointer<UInt8>'`.
- **Por qué pasó:** `CVPixelBufferGetBaseAddressOfPlane` devuelve `UnsafeMutableRawPointer?`; al llamar `.assumingMemoryBound(to: UInt8.self)` produce `UnsafeMutablePointer<UInt8>`, y Swift no lo convierte implícitamente a `UnsafePointer<UInt8>` al asignarlo a una propiedad `let`.
- **Cómo se resolvió:** Envolver con `UnsafePointer(yBase.assumingMemoryBound(to: UInt8.self))` en [MeshData.swift](Sources/Models/MeshData.swift).
- **Regla para el futuro:** Si la propiedad es inmutable (`UnsafePointer<T>`), hacer explícita la conversión `UnsafePointer(...)` o declarar la propiedad como `UnsafeMutablePointer<T>`.

---

### 4. Desalineación de memoria ARM64: stride de 12 bytes vs 16 bytes
- **Qué pasó:** Riesgo silencioso de crash (`EXC_BAD_ACCESS` / lectura corrupta) al leer buffers de `ARMeshGeometry` y al construir buffers de `MDLMesh`.
- **Por qué pasó:**
  - En Swift, `SIMD3<Float>` tiene tamaño de 12 bytes pero **stride y alineación de 16 bytes**.
  - En `ARKit`, `ARGeometrySource` empaqueta vértices y normales con stride de **12 bytes** (3 × `Float32` sin padding). Hacer `assumingMemoryBound(to: SIMD3<Float>.self).pointee` sobre un puntero a 12 bytes viola la alineación de 16 bytes en ARM64.
  - Igualmente, pasar `[SIMD3<Float>]` directo a un `MDLVertexBufferLayout(stride: 24)` corrompe la geometría.
- **Cómo se resolvió:**
  - En [MeshData.swift](Sources/Models/MeshData.swift) y [LiDARSessionController.swift](Sources/Capture/LiDARSessionController.swift), leemos las 3 coordenadas con `loadUnaligned(fromByteOffset: 0/4/8, as: Float.self)`.
  - Para `MDLMesh` definimos `PackedVertex` (6 `Float` planos = **24 bytes exactos**), validado automáticamente por `MeshDataTests.testPackedVertexStrideIs24Bytes`.
- **Regla para el futuro:** Nunca usar `SIMD3<Float>` dentro de buffers binarios empaquetados para Metal/ModelIO ni hacer `assumingMemoryBound(to: SIMD3<Float>.self)` sobre `ARGeometrySource`.

---

### 5. `switch` no exhaustivos con `@unknown default:`
- **Qué pasó:** Riesgo/error de exhaustividad en `ObjectCaptureSession.Feedback` y `MDLIndexBitDepth`.
- **Por qué pasó:** `@unknown default:` solo satisface el compilador si ya cubriste todos los casos *conocidos* del SDK actual. Si faltan casos conocidos (como `.invalid` en `MDLIndexBitDepth`, o `.overCapturing` / `.objectNotFlippable` en `ObjectCaptureSession.Feedback`), Swift rechaza `@unknown default:`.
- **Cómo se resolvió:** Agregamos `case .invalid: return 0` en [MeshData.swift](Sources/Models/MeshData.swift) y usamos `default:` en `translateFeedback` dentro de [ObjectCaptureFlowView.swift](Sources/Capture/ObjectCaptureFlowView.swift).
- **Regla para el futuro:** Usar `default:` (o enumerar todos los casos del SDK objetivo) en enums de frameworks extensibles de Apple.

---

### 6. `MDLAsset.canExportFileExtension("usdz") == false` (Bug real atrapado por SDET)
- **Qué pasó:** En Run #7, los tests compilaron y corrieron por primera vez, y `testUSDZExportAndRoundTripReload` falló en `MeshExporter.swift:176` con `formatNotSupported("usdz")`.
- **Por qué pasó:** `MDLAsset.canExportFileExtension("usdz")` devuelve `false` en ciertos entornos macOS/iOS (o exporta vacío sin escena USD configurada). Como `LiDARScannerView.performSave()` llamaba `exportUSDZ` primero y abortaba todo si fallaba, el usuario habría perdido el escaneo entero en el iPhone.
- **Cómo se resolvió:**
  1. En [MeshExporter.swift](Sources/Export/MeshExporter.swift): si `MDLAsset.export` no está disponible o produce archivo vacío, `exportUSDZ` usa **`SCNScene(mdlAsset: asset).write(to: url, ...)`** como fallback nativo robusto.
  2. En [LiDARScannerView.swift](Sources/Capture/LiDARScannerView.swift): `performSave()` exporta **OBJ primero** (siempre garantizado) y luego intenta USDZ sin abortar el guardado si USDZ fallara.
  3. En [MeshExporterTests.swift](Tests/MeshExporterTests.swift): validamos round-trip verificando existencia, geometría no vacía y proporciones cúbicas.
- **Regla para el futuro:** Nunca depender de un único formato propietario como punto único de fallo al guardar capturas del usuario; los tests SDET valen oro para detectar APIs traicioneras de Apple antes de instalar el `.ipa`.

---

### 7. `ObjectCaptureSession` y `PhotogrammetrySession` no existen en `iphonesimulator`
- **Qué pasó:** Al compilar tests bajo destino iOS Simulator, RealityKit omite las APIs de Object Capture porque dependen de cámara física y LiDAR.
- **Cómo se resolvió:** En [ObjectCaptureFlowView.swift](Sources/Capture/ObjectCaptureFlowView.swift) envolvimos toda la implementación real en `#if !targetEnvironment(simulator)` y pusimos una vista informativa dentro de `#if targetEnvironment(simulator)` (separando declaraciones `struct` completas para mantener las llaves balanceadas).
- **Regla para el futuro:** Todo código exclusivo de hardware (`ObjectCaptureSession`, cámaras AVFoundation avanzadas) debe aislarse con `#if !targetEnvironment(simulator)` si el target iOS se compila alguna vez para simulador.

---

### 8. Logs de GitHub Actions con `403 Forbidden` vía API pública
- **Qué pasó:** En los runs #1 y #2, la API de GitHub devolvió `(403) Prohibido` al intentar leer el log crudo sin autenticación, dejándonos a ciegas ante un genérico `exit code 65`.
- **Cómo se resolvió:** En [.github/workflows/build-ipa.yml](.github/workflows/build-ipa.yml):
  1. Guardamos la salida con `| tee test.log` y `| tee build.log` usando `set -o pipefail`.
  2. Agregamos un paso `if: failure()` llamado **Report Xcode Errors as Annotations** que extrae las líneas `error:` de ambos logs y las imprime como `::error file=...,line=...::...`. Esas anotaciones sí son legibles públicamente en `/check-runs/{id}/annotations`.
  3. Añadimos `if: success() || failure()` en `Build unsigned iOS app` para ver errores de `iphoneos` aunque falle un test previo.
- **Regla para el futuro:** Todo workflow en repositorios donde no haya CLI autenticado debe emitir anotaciones `::error::` parseadas desde `xcodebuild`.

---

### 9. Saturación de runners `macos-latest` (`arm64`) y `brew` lento (8 minutos)
- **Qué pasó:**
  - En Run #3, `macos-latest` (`arm64`) estuvo en cola hasta cancelarse solo: `The job was not acquired by Runner of type hosted even after multiple attempts`.
  - En Run #4, `brew install xcodegen` tardó **8 minutos** actualizando fórmulas de Homebrew.
  - Los runs viejos atascados seguían consumiendo tiempo al hacer push de correcciones.
- **Cómo se resolvió en [build-ipa.yml](.github/workflows/build-ipa.yml):**
  - Cambiamos el runner por defecto a **`macos-15-intel`** (con selector manual en `workflow_dispatch`).
  - Añadimos `HOMEBREW_NO_AUTO_UPDATE: "1"` y `HOMEBREW_NO_INSTALL_CLEANUP: "1"` (bajó `Install XcodeGen` de 8 min a **7 segundos**).
  - Añadimos `concurrency: { group: build-ipa-${{ github.ref }}, cancel-in-progress: true }` y `timeout-minutes` en cada paso pesado.
- **Regla para el futuro:** Nunca usar `brew install` en CI sin `HOMEBREW_NO_AUTO_UPDATE=1`, y siempre configurar `concurrency` + `timeout-minutes` desde el commit #1.

---

### 10. Simulador de iOS colgado (>10 min) en VM Intel sin GPU
- **Qué pasó:** En Runs #4 y #6, `xcodebuild test` sobre iOS Simulator se quedó colgado indefinidamente (>10–13 min) intentando arrancar `CoreSimulator` / `SpringBoard` + `ARView` dentro de una VM Intel x86_64 sin aceleración gráfica.
- **Cómo se resolvió:**
  1. En [LidarForgeApp.swift](Sources/App/LidarForgeApp.swift), detectamos `XCTestConfigurationFilePath` para no instanciar `MainTabView` / `ARView` si alguna vez corre bajo `TEST_HOST`.
  2. Creamos un target de pruebas nativo de **macOS** (`LidarForgeCoreTests` en [project.yml](project.yml)) compilando directamente los 5 archivos del núcleo (`ScanMetadata`, `MeshData`, `MeshExporter`, `ScanStore`, `WiFiTransferServer`) con `#if canImport(ARKit) && os(iOS)` y `#if canImport(UIKit)`. Así los tests SDET corren en segundos sin arrancar ningún Simulador, e inmediatamente después compilamos `LidarForge` para `-sdk iphoneos`.
- **Regla para el futuro:** Mantener la lógica de negocio, geometría, persistencia y red desacoplada de `UIKit`/`ARKit` para poder testearla nativamente en `macOS` a máxima velocidad.

---

### 11. Homebrew en macOS Intel compila `xcodegen` desde fuente (~6.5 min)
- **Qué pasó:** En Run #8, aunque activamos `HOMEBREW_NO_AUTO_UPDATE=1`, Homebrew advirtió que dejó de publicar botellas precompiladas para Intel `x86_64` y compiló XcodeGen desde fuente en ~6m30s.
- **Cómo mitigarlo:** GitHub retirará los runners Intel macOS en 2027. Dejamos el selector `runner` en `workflow_dispatch` para probar `macos-15` (`arm64`) en cuanto haya menos cola.

---

### 12. Escaneos LiDAR grises (sin color)
- **Qué pasó:** Al abrir un escaneo LiDAR en el visor o en Blender, toda la malla salía gris uniforme.
- **Por qué pasó:**
  1. `buildMeshData` solo tomaba color del **último** `ARFrame` al presionar Guardar, dejando sin color todo lo escaneado segundos antes.
  2. `makeMDLMesh` en `MeshExporter.swift` solo empaquetaba posición y normal (`PackedVertex`), sin atributo de color por vértice, y `exportUSDZ` usaba `MDLAsset` primero.
- **Cómo se resolvió:**
  1. Creamos [ColorKeyframeBuffer.swift](Sources/Capture/ColorKeyframeBuffer.swift) para capturar hasta 60 miniaturas RGB (`240×180`) + malla de profundidad (`64×48`) cada `0.15 m` / `12°` / `0.65 s` durante el escaneo, proyectando el mejor ángulo libre de oclusión sobre cada vértice.
  2. `MeshExporter.makeSCNGeometry` ahora adjunta un `SCNGeometrySource` con semántica `.color`, material blanco para no teñir los vértices, y `exportUSDZ` exporta vía SceneKit primero para conservar los colores en `.usdz` y `.obj`.

---

### 13. Modelos deformados o cortados en el visor 3D
- **Qué pasó:** Los dos primeros escaneos se veían "raros" o incompletos al abrirlos.
- **Por qué pasó:**
  1. `limitRangeTo4m` venía activado por defecto y medía distancia contra la *última* posición de la cámara, cortando partes del cuarto o del objeto escaneado desde otro ángulo.
  2. En [Model3DViewer.swift](Sources/UI/Model3DViewer.swift), los materiales de mallas abiertas eran de una sola cara (*single-sided*) y la cámara no se auto-encuadraba al centro/radio del `boundingBox`.
- **Cómo se resolvió:** Desactivamos `limitRangeTo4m` por defecto (`false`), forzamos `material.isDoubleSided = true` en toda la jerarquía del visor y añadimos cámara auto-centrada (`SCNLookAtConstraint`) + luz ambiental suave.

---

### 14. Cierre inesperado en Object Capture al girar/pulsar botones y diagnóstico sin Mac
- **Qué pasó:** La app se cerró de golpe durante el escaneo de objeto único y, sin Mac conectada con Xcode, no había consola visible.
- **Por qué pasó:**
  1. Llamar `beginNewScanPassAfterFlip()` cuando el objeto tiene feedback `.objectNotFlippable`, o tocar dos veces rápido un botón mientras cambia `ObjectCaptureSession.state`, dispara un trap interno en RealityKit.
  2. `PhotogrammetrySession` convivía en memoria con `MeshData.from(url:)` al terminar la reconstrucción (pico de RAM en 6 GB).
- **Cómo se resolvió:**
  1. En [ObjectCaptureFlowView.swift](Sources/Capture/ObjectCaptureFlowView.swift), validamos el `activeSession.state` en vivo dentro de cada botón, bloqueamos doble toque (`isTransitioning`), mostramos **"Otra pasada (sin voltear)"** (`beginNewScanPass()`) si hay `.objectNotFlippable`, y aislamos `PhotogrammetrySession` en una función separada para liberarla antes de leer el USDZ.
  2. Creamos [AppLogger.swift](Sources/Utils/AppLogger.swift) guardando logs persistentes en `Archivos → LidarForge → Logs`, visibles también dentro de la pestaña **Enviar a PC** y en `http://<IP>:8080/logs`.

---

## Lecciones Científicas y de Hardware (iPhone 12 Pro Max)

De la revisión de papers (*Scientific Reports* — Luetzenburg et al., MDPI, ISPRS) y foros de desarrolladores:
1. **Rango óptimo del dToF:** La matriz nativa es dispersa (`192 × 256` puntos). La mejor precisión (~`±1 cm`) ocurre entre **0.5 m y 3.5 m**. Debajo de `0.35 m` o arriba de `4.0 m` aumenta el ruido.
2. **Objetos pequeños (`< 10 cm`):** El LiDAR puro pierde detalle fino entre haces láser; para piezas pequeñas (llaves, cuchillos, figuras) usar **Object Capture** (fotos + LiDAR).
3. **Drift de ARKit:** En recorridos `> 12 m` sin cerrar lazos (*loop closure*), la odometría visual-inercial (VIO) acumula error.
4. **Superficies brillantes o transparentes:** Vidrio, agua y metal espejo desvían el láser infrarrojo; usar spray escaneador mate sublimable o talco temporal.
5. **Límite de 6 GB de RAM en Object Capture:** Liberar `ObjectCaptureSession = nil` y esperar ~0.35 s antes de crear `PhotogrammetrySession` (`.detail = .reduced`), manteniendo las capturas entre **40 y 120 fotos** (avisar sobre `150` fotos) para evitar cierres del sistema operativo (*Jetsam*).

---

## Checklist Rápido Antes de Cada `git push`
1. Verificar en Windows que XML (`Info.plist`), JSON (`Assets.xcassets`) y delimitadores `{}` / `()` de todos los `.swift` estén balanceados.
2. Confirmar que todo código nuevo de geometría/exportación/almacenamiento siga compilando tanto en `macOS` (`LidarForgeCoreTests`) como en `iphoneos` (`LidarForge`).
3. No usar `assumingMemoryBound(to: SIMD3<Float>.self)` sobre punteros de 12 bytes ni clases inventadas de `ModelIO`.
4. Si un run está activo en GitHub Actions, esperar a que termine antes de hacer otro push (porque `concurrency: cancel-in-progress: true` lo cancelará).
