# Image Processor

Open Image Processor from the menu-bar panel or Launcher. Processing takes place locally.

1. Add images and folders from the upper-right toolbar or drag them into the workspace. Clear Queue removes all items from the queue. Folder imports include subfolders and skip hidden entries, packages, symbolic links, and the default processed subfolder.
2. Choose an operation in the left sidebar and adjust its settings in the right panel. You can set the parameters before adding images to the preview in the center.
3. Select a thumbnail to preview an image in the canvas. For a merge, drag thumbnails to reorder them or use Move Up and Move Down in the context menu. The queue order determines the PDF page order, GIF frame order, and image placement.
4. Open Settings and use Output Location under Output Settings to check where files will be saved or choose another folder. By default, files go into an `已处理` (Processed) subfolder inside each original image's folder. Merged files use the first image in the queue to determine the parent folder.
5. After export, switch between the original and result in the canvas, use Quick Look, or reveal the result in Finder. For manual cropping, move the selection, resize it from a corner, or use the sliders, then save or skip each image.

Each export uses a new filename. Cancellation retains completed files and discards any file still being encoded. In Output Settings, enter a filename suffix to save it automatically and see an example. Leave the field blank to use the default naming. Use Restore Default to reset the output location.

The export format picker lists the encoders available on the current Mac. Single-image operations preserve the input format when a matching encoder is available, except when the selected operation specifies a format. Rounded corners and rotation use PNG to retain transparency. A compression size limit uses JPEG when the original format has no available lossy encoder. If the image cannot fit the limit at the current dimensions, the queue shows an error.

Inputs and individual output canvases are limited to 64 megapixels. Animated or multi-page images can be previewed in the queue. Export operations require single-frame inputs to avoid dropping frames or pages. GIF export builds a new animation from the queue and fits each frame within the first image's dimensions.
