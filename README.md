# LidarForge — Escáner 3D LiDAR y Object Capture para iPhone (Fase 1)

App nativa de iOS diseñada para aprovechar al máximo el sensor **LiDAR** del **iPhone 12 Pro Max** (y modelos Pro posteriores) de forma 100% local, sin suscripciones ni límites, compilable desde **Windows** usando **GitHub Actions + XcodeGen** e instalable sin Mac mediante **Sideloadly**.

---

## Funciones incluidas (Fase 1)

1. **Escaneo LiDAR en tiempo real (`ARKit`)**
   - Visualización de malla 3D en vivo sobre la cámara.
   - Conteo de vértices, triángulos, distancia central y confianza de profundidad en vivo (`Alta` / `Media` / `Baja`).
   - Alertas de rango óptimo (`0.5–3.5 m`), aviso de posible drift si recorres `> 12 m`, alerta térmica y filtro opcional para ruido lejano (`> 4.0 m`) y para **quitar piso, paredes y techo**.
   - Muestreo de color de vértices desde la cámara trasera.

2. **Object Capture on-device (`RealityKit` · iOS 17+)**
   - Escaneo guiado de objetos con aislamiento automático de fondo (mesa/piso).
   - Recomendado para piezas `< 10 cm` o cuando necesitas **texturas PBR fotorrealistas** directo en el iPhone.
   - Gestión segura de memoria para dispositivos de 6 GB de RAM (alerta sobre 150 fotos).

3. **Suite automatizada SDET (`LidarForgeTests`)**
   - Pruebas unitarias en Simulador iOS dentro de GitHub Actions que verifican: layout de vértices (`PackedVertex` 24 bytes), exportación exacta binaria STL/OBJ/PLY/USDZ, reparación *watertight* (`MDLVoxelArray`), persistencia en `ScanStore` y protección contra Path Traversal / XSS en el servidor Wi-Fi.

3. **Exportación universal libre de pagos**
   - **USDZ** (compatible con Apple QuickLook / AR, Reality Composer y Blender).
   - **OBJ** (Blender, Maya, Unity, Unreal).
   - **STL** (malla directa).
   - **STL Sólido (Impresión 3D / Watertight)** mediante voxelización (`MDLVoxelArray`) para cerrar huecos antes de mandar a Cura/Bambu Studio/PrusaSlicer.
   - **PLY** (nubes de puntos y mallas).

4. **Visor 3D + Galería + Respaldo en app Archivos**
   - Visor interactivo con rotación, zoom, modo Wireframe y vista **AR / QuickLook**.
   - Dimensiones exactas en **cm** y **mm**.
   - Todos los escaneos se guardan en `Archivos → En mi iPhone → LidarForge → Scans` para que nunca los pierdas aunque re-firmes la app cada 7 días.

5. **Servidor Wi-Fi integrado para Windows**
   - Enciende el servidor en la pestaña **Enviar a PC**, abre `http://<IP-de-tu-iPhone>:8080` en tu navegador de Windows (o escanea el QR) y descarga tus archivos `.usdz`, `.obj`, `.stl` y `.ply` sin cables.

---

## Stack Técnico

- **Lenguaje:** Swift (Swift 5 mode) + SwiftUI
- **Sensores / 3D:** `ARKit`, `RealityKit` (`ObjectCaptureSession`, `PhotogrammetrySession`), `ModelIO`, `SceneKit`, `QuickLook`
- **Red local:** `Network.framework` (`NWListener` / `NWConnection`)
- **Generación de proyecto:** XcodeGen (`project.yml`)
- **CI/CD en la nube:** GitHub Actions (`macos-latest`)

---

## Paso 1: Subir este proyecto a GitHub desde Windows

1. Crea un repositorio nuevo en [github.com](https://github.com/new) (puede ser **privado** o público, llamado por ejemplo `LidarForge`, sin README ni `.gitignore` iniciales).
2. Abre una terminal en `C:\Users\Predator-700\Documents\Proyectos\LiDAR_Phone` y ejecuta:

```powershell
git init
git branch -M main
git add .
git commit -m "Initial LidarForge Phase 1"
git remote add origin https://github.com/TU_USUARIO/LidarForge.git
git push -u origin main
```

---

## Paso 2: Descargar el `.ipa` compilado en GitHub Actions

1. Entra a tu repositorio en GitHub y haz clic en la pestaña **Actions**.
2. Verás el workflow **Build iOS IPA** ejecutándose en una Mac virtual gratuita (tarda ~3 a 5 minutos).
3. Cuando aparezca el check verde ✅, entra a esa ejecución.
4. Baja hasta la sección **Artifacts** y descarga **`LidarForge-iOS-IPA`** (contiene `LidarForge.ipa`). Descomprime el `.zip` en tu carpeta de Descargas.

---

## Paso 3: Instalar en tu iPhone 12 Pro Max desde Windows (Sin Mac ni Jailbreak)

> **Consejo de seguridad:** Crea un **Apple ID secundario gratuito** (solo para firmar tus apps en Sideloadly). No necesitas cerrar sesión de tu iCloud ni App Store principal en el iPhone.

1. Instala **iTunes** (versión clásica de Apple, no Microsoft Store si da problemas de drivers) o la app **Dispositivos Apple** en Windows para que reconozca el iPhone por USB.
2. Descarga e instala **Sideloadly** en Windows.
3. Conecta tu iPhone 12 Pro Max por cable USB y toca **Confiar** si el iPhone pregunta.
4. Abre **Sideloadly**, arrastra `LidarForge.ipa` a la ventana, escribe tu **Apple ID secundario** y haz clic en **Start**.
5. Cuando termine, aparecerá el ícono de **LidarForge** en tu iPhone.
6. La primera vez, habilita en tu iPhone:
   - **Ajustes → Privacidad y seguridad → Modo Desarrollador** (Activar y reiniciar si lo pide).
   - **Ajustes → General → VPN y gestión de dispositivos → [Tu Apple ID secundario] → Confiar**.

*(Nota: Con una cuenta gratuita de Apple la firma dura 7 días. Al séptimo día solo vuelves a pasar el mismo `.ipa` con Sideloadly o usas SideStore sin borrar la app, y tus modelos seguirán intactos).*

---

## Paso 4: Pasar tus modelos 3D a la PC por Wi-Fi

1. Conecta tu iPhone y tu PC al mismo Wi-Fi.
2. Abre **LidarForge** → pestaña **Enviar a PC** → **Encender servidor Wi-Fi**.
3. Abre la dirección `http://192.168.x.x:8080` en Chrome o Edge en tu PC y descarga cualquier formato directamente.

---

## Bitácora técnica y lecciones aprendidas

Consulta [LESSONS_LEARNED.md](LESSONS_LEARNED.md) para ver el registro detallado de los errores de SDK, memoria ARM64, exportación USDZ y CI/CD que resolvimos durante el desarrollo y cómo evitarlos en futuras fases.
