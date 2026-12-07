# Centrado para iPhone y iPad (TrueDepth)

App nativa que mide DP de lejos, DP monocular, DP de cerca, alturas, vértice, pantoscópico y medidas del armazón
con la cámara de Face ID. No necesita tarjeta ni cinta: la cámara TrueDepth mide la profundidad real.

Requiere iPhone X o posterior, o iPad Pro con Face ID. iOS 16 o superior.

---

## Opción gratis: Windows + Sideloadly (sin pagar Apple)

1. Sube el proyecto a GitHub (paso 1 de abajo). Usa un repositorio **público** para que los minutos de compilación
   en Mac sean ilimitados; en uno privado tienes ~200 minutos de Mac al mes, suficientes para unas 15 compilaciones.
2. En **Actions → iOS**, espera a que terminen "Compilar" y "Generar IPA". Abre la ejecución y descarga
   **Centrado-ipa** (abajo, en *Artifacts*). Descomprime: queda `Centrado.ipa`.
3. En la PC instala **iTunes e iCloud desde apple.com** (no los de Microsoft Store) y luego **Sideloadly** (sideloadly.io).
4. En el iPhone: Ajustes → Privacidad y seguridad → **Modo de desarrollador** → activar y reiniciar.
5. Conecta el iPhone por cable, confía en la PC. En Sideloadly escribe tu Apple ID, arrastra `Centrado.ipa` y presiona **Start**.
6. En el iPhone: Ajustes → General → **VPN y gestión de dispositivos** → tu Apple ID → **Confiar**.
7. Cada 7 días la app deja de abrir: conecta el iPhone y vuelve a darle Start en Sideloadly (no borres la app, así se
   conservan los pacientes).

## Opción con cuenta de pago: TestFlight (dura 90 días por versión, sin cable)

Necesitas: cuenta de **Apple Developer** (99 USD/año) y una cuenta gratis de **GitHub**.

### 1. Sube el proyecto a GitHub
1. En github.com → **New repository** → nombre `centrado-ios` → **Private** → Create.
2. En el repositorio: **Add file → Upload files** y arrastra el contenido de esta carpeta (`ios/`, `.github/`, `LEEME.md`).
   - Si la carpeta `.github` no se sube al arrastrarla (algunos sistemas ocultan las carpetas con punto):
     **Add file → Create new file**, escribe como nombre `.github/workflows/ios.yml` y pega el contenido del archivo.
3. Commit. En la pestaña **Actions** verás "iOS" corriendo. Si sale ✅, el código compila. Si sale ❌, abre el paso
   "Compilar para el simulador" y copia los errores: con eso se corrigen.

### 2. Prepara Apple (en el navegador, desde cualquier equipo)
1. **Team ID**: developer.apple.com → Account → Membership details → *Team ID* (10 caracteres).
2. **Bundle ID**: developer.apple.com → Certificates, IDs & Profiles → Identifiers → **+** → App IDs → App
   → descripción "Centrado", Bundle ID explícito, por ejemplo `mx.tuoptica.centrado`.
3. **La app en App Store Connect**: appstoreconnect.apple.com → Apps → **+** → New App → iOS, nombre "Centrado",
   idioma Español (México), el Bundle ID del paso anterior, SKU `centrado`.
4. **Llave de API**: App Store Connect → Users and Access → **Integrations** → App Store Connect API →
   Team Keys → **+** → nombre "GitHub", acceso **Admin** → Generate. Descarga el archivo `.p8`
   (solo se puede descargar una vez) y anota el **Key ID** y el **Issuer ID**.

### 3. Guarda los secretos en GitHub
Repositorio → Settings → Secrets and variables → Actions → **New repository secret**, uno por uno:

| Nombre          | Valor                                                    |
|-----------------|----------------------------------------------------------|
| `APPLE_TEAM_ID` | tu Team ID                                               |
| `BUNDLE_ID`     | el Bundle ID, p. ej. `mx.tuoptica.centrado`              |
| `ASC_KEY_ID`    | Key ID de la llave                                       |
| `ASC_ISSUER_ID` | Issuer ID                                                |
| `ASC_KEY_P8`    | abre el `.p8` con el Bloc de notas y pega TODO el texto  |

### 4. Compila y sube a TestFlight
Actions → **iOS** → **Run workflow** → deja marcado "Subir a TestFlight" → Run.
Tarda ~15 minutos. Después, en App Store Connect → TestFlight verás la versión (Apple la procesa ~10–30 min).

### 5. Instala en tu iPhone
1. Descarga **TestFlight** de la App Store.
2. App Store Connect → TestFlight → Internal Testing → **+** → agrega tu correo de Apple.
3. Te llega una invitación; ábrela en el iPhone e instala "Centrado".

Cada vez que cambies el código: Actions → Run workflow, y TestFlight te avisa que hay versión nueva.

---

## Cómo mide (y por qué es preciso)

1. **Captura guiada**: solo dispara cuando la cabeza está derecha (< 2°), de frente (< 4°), la cámara a la altura de
   los ojos, a 33–55 cm, ojos abiertos y sin movimiento.
2. **Ráfaga de 12 cuadros con profundidad**. Durante la ráfaga la pantalla se pone negra con una luz blanca junto a la
   cámara: así aparece el **reflejo corneal** casi en el eje de la cámara, igual que en un pupilómetro.
3. En cada cuadro:
   - Se ajusta un círculo al borde del iris (análisis de bordes con rechazo de valores atípicos, precisión subpíxel).
   - Dentro del iris se busca el reflejo corneal.
   - La **profundidad real** sale del mapa TrueDepth alrededor del ojo.
   - El punto se lleva a 3D y se ubica el **centro de rotación del ojo** 13.5 mm detrás de la córnea, sobre el eje visual.
4. **DP de lejos** = distancia horizontal entre los dos centros de rotación. Como los ojos convergen hacia la cámara, en
   el centro de rotación esa convergencia ya no afecta: la fórmula es exacta a cualquier distancia (verificado numéricamente).
5. Se toma la **mediana** de los cuadros, se descartan los atípicos y se estima el margen de error.
6. **Armazón en 3D**: con los bordes del aro (detectados y confirmados) y su profundidad se ajusta el plano del lente.
   De ahí salen la altura (en el plano real del lente), el vértice, el pantoscópico (respecto a la gravedad) y A, B, DBL.
7. **Doble medición**: "Medir otra vez" combina capturas y avisa si difieren más de 0.5 mm.
8. **Validación**: escribe el valor del pupilómetro en cada resultado. La pantalla Validación calcula el sesgo, la
   desviación, los límites de acuerdo (Bland-Altman) y, con 10 o más casos, puede corregir el sesgo de escala.

## Qué revisar en la primera prueba

- En la revisión, que las cruces caigan sobre los reflejos de las pupilas. Si caen lejos de los ojos, avísame:
  sería un problema de orientación de la cámara en tu modelo de iPhone.
- Mide a 10 personas con pupilómetro y revisa Validación. Meta: error promedio ≤ 0.5 mm.

## Estructura

```
ios/project.yml            proyecto (XcodeGen lo convierte en .xcodeproj)
ios/Centrado/App           arranque, colores
ios/Centrado/Core          matemáticas, visión (iris, reflejo, bordes), motor de medición
ios/Centrado/Capture       sesión ARKit, captura guiada y ráfaga
ios/Centrado/Review        marcado con mira fija y flujo de medición
ios/Centrado/UI            inicio, resultados, pacientes, validación, ajustes
.github/workflows/ios.yml  compilación en la nube y subida a TestFlight
```

## Novedades (v0.7)
- Guía por voz en español durante la captura (se activa/desactiva con el altavoz o en Ajustes) y vibración cuando todo está listo.
- Nuevo indicador "Mirada": la captura automática espera a que el paciente mire directo a la cámara.
- 16 fotos por captura por defecto; se descartan las borrosas o con la mirada desviada antes de promediar.
- Verificación cruzada de la DP contra el modelo 3D de la cara: avisa si hay una diferencia grande (>5 mm).
- Botón "aceptar los N puntos detectados" en la revisión para ir más rápido.

## Novedades (v0.8)
- **Voltear la cámara** (botón junto al disparador, o en "Nueva medición"):
  - Frontal (Face ID / TrueDepth): la pantalla mira al paciente; la voz guía.
  - Trasera (LiDAR, solo iPhone Pro / iPad Pro): el óptico sostiene el celular y ve la pantalla.
    Vision localiza ojos y nariz, el LiDAR da la distancia real y se usa el mismo motor de medición.
    Durante la ráfaga se enciende una luz tenue junto a la lente: sirve de punto de fijación y da el reflejo corneal.
- **Ángulo pantoscópico con el nivel del celular** (±0.5°):
  paciente en postura natural mirando lejos; se apoya la parte trasera del celular sobre el lente,
  tocando el aro arriba y abajo; se fija solo cuando está quieto. Se puede medir OD y OI y usar el promedio.
  El valor reorienta el plano del armazón y recalcula alturas y vértice.
  Calibración opcional una sola vez contra el marco de una puerta.
  Disponible en Resultados ("Medir con el nivel del celular") y como herramienta en la pantalla de inicio.
