# Foto Nítida

## Requisitos
- Un Mac con Xcode 16 o posterior
- iPhone con iOS 17 o posterior (la cámara no funciona en el simulador)

## Instalar en tu iPhone
1. Descomprime y abre `FotoNitida.xcodeproj`.
2. Selecciona el proyecto → Signing & Capabilities → elige tu Team (sirve tu Apple ID).
3. Si Xcode dice que el identificador ya existe, cambia `com.example.FotoNitida` por uno tuyo.
4. Conecta el iPhone, selecciónalo arriba y pulsa ▶. Si lo pide, activa el Modo de desarrollador en el iPhone.
5. En la app, toca el engranaje y pega tu clave de API (se crea en https://console.anthropic.com; se cobra por uso).

Sin clave, desactiva "Ajustar luz y color con Claude": la mejora de resolución funciona sin internet.

## Qué hace cada parte
- **Resolución:** Real-ESRGAN dentro del iPhone.
- **Luz y color:** Claude mira una copia reducida y recomienda ajustes; Core Image los aplica.

## Límites
- La salida está limitada a 50 megapíxeles: una foto de 12 MP llega a 2×.
- El modelo reconstruye detalle estimado. No recupera texto o rasgos que no se captaron, y puede alisar texturas.
- El resultado se guarda en sRGB y sin los metadatos originales.

## Antes de publicar en la App Store
No distribuyas una clave de API dentro de la app. Usa un servidor propio que guarde la clave.

## Licencia del modelo
Real-ESRGAN, © Xintao Wang, licencia BSD-3-Clause (https://github.com/xinntao/Real-ESRGAN).
Conversión a Core ML: https://huggingface.co/mlboydaisuke/Real-ESRGAN-x4-CoreML
Incluye el texto de la licencia si publicas la app.
