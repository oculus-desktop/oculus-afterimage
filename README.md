# oculus-afterimage

Keeps the greeter's last frame on the screen while the user's session starts, so the console (text and cursor) never
shows between the two compositors. Written in Vala; ships as the RPM `oculus-afterimage`. See
`docs/adr/0035-afterimage.md`.

- The greeter's compositor writes `/run/oculus-afterimage/frame-<x>x<y>.png` for each monitor and sends `hold` to
  `/run/oculus-afterimage/hold.sock` while it still owns the display.
- The helper (root, socket-activated) opens each DRM device that drives an output and prepares a dumb buffer with the
  frame for every active CRTC. Keeping the devices open stops the kernel restoring the console. When the compositor
  exits, the helper takes DRM master, sets the buffers and drops master again for the next compositor.
- The user's compositor shows the same frame in an overlay and sends `release`; the helper lets go of the devices and
  removes the frames. After 30 seconds it does so by itself.

The stock kernel has no `/dev/fb0`, so nothing here uses the framebuffer console.

Try a display and driver by hand (this ends the graphical session; run it from a text console or over SSH):

```
tests/hardware-spike.sh
```
