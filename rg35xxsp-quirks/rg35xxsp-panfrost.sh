# Mali-G31 (H700) panfrost has no hardware blitter for tiled texture copies.
# Disabling the copy-image extensions makes emulators (e.g. PPSSPP) use fast
# GPU shader/FBO blits instead of synchronous CPU untile/copy fallbacks.
# Adapted from the ROCKNIX H700 006-panfrost quirk.
export MESA_EXTENSION_OVERRIDE="-GL_OES_copy_image -GL_EXT_copy_image -GL_NV_copy_image -GL_ARB_copy_image${MESA_EXTENSION_OVERRIDE:+ $MESA_EXTENSION_OVERRIDE}"
