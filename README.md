# Capcom vs. SNK Pro para macOS Apple Silicon

[English](README.en.md)

Actualización comunitaria de **Capcom vs. SNK: Millennium Fight 2000 Pro** para Dreamcast (edición japonesa **T-1247M**, GDI). Este es el primer juego, no Capcom vs. SNK 2.

## Portable v1.1

- Incorpora la corrección del K.O. de la v0.6.4: ordena las transparencias por píxel en el renderizador Vulkan.
- Añade scanlines finas de un píxel, opcionales, al 8 %, 12 % o 18 %. Vienen apagadas y se aplican al iniciar la siguiente partida.
- Genera una carpeta portable independiente. Deja intacta la instalación anterior y copia la tarjeta VMU local si encuentra una válida.

## Actualizar una instalación existente

**Esto es un actualizador, no un instalador desde cero.** Requiere un Mac Apple Silicon, una copia propia del GDI japonés con sus pistas y los datos ya preparados en la instalación local de CvS Pro. La receta usa la estructura del proyecto validado: `/Volumes/M2Lenovo/DC_PORTS/CVSNK`, con Dreamcomp en `Herramientas/dreamcomp/engine` y una compilación Vulkan funcional en `Compilacion_ARM64/Engine_Vulkan`. La revisión de referencia para el parche es [Dreamcomp `2f7b7c3`](https://github.com/danielgomesvieira2000/dreamcomp/tree/2f7b7c333e1600ba70c506b86ae1789edf8d5447).

Requiere Xcode Command Line Tools, Python 3, Ninja, SDL3, Vulkan Loader, MoltenVK y `glslc` (Shaderc). Desde una copia de este repositorio, ejecuta:

```bash
bash CVSNK-Pro-Portable-v1.1-M4.command
```

El script recompila los componentes de vídeo, enlaza la compilación existente y prueba el arranque durante 200 fotogramas con el filtro apagado y al 12 %. Si las pruebas pasan, crea `Portable_CVSNK_v1.1` en la raíz del proyecto. Mantén juntos la aplicación y `CVSNK_Data`.

**Validación:** el arreglo del K.O. v0.6.4 se probó jugando en un Mac mini M4. Para esta publicación se verificó la sintaxis del script y sus bloques Python, la aplicación de los cambios sobre el código de referencia y un caso sintético de transparencia. No se ha verificado de extremo a extremo una instalación limpia ni la nueva portable con scanlines.

**Créditos:** actualización de EddyKine sobre [Dreamcomp](https://github.com/danielgomesvieira2000/dreamcomp). Los cambios del motor se comparten bajo su [licencia GPL-2.0](LICENSE). Proyecto no oficial. No contiene imágenes ni datos del juego, BIOS, partidas, arte, bibliotecas ni ejecutables precompilados. No subas la carpeta portable generada.
