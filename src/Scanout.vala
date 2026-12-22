/*
 * Keeps a picture on the display across the exit of one compositor and the start of the next.
 *
 * The stock Fedora kernel has no /dev/fb0 (CONFIG_FB_DEVICE is off), so the framebuffer console cannot be painted. What
 * is done instead: while the greeter's compositor still owns the display, this opens every DRM device that drives an
 * output and makes a dumb buffer holding the picture for each active CRTC. Holding the device open also keeps the
 * kernel from restoring the framebuffer console (that only happens when the last user of the device goes away). When
 * the compositor exits and gives up DRM master, the buffers go on screen, and master is dropped again at once so the
 * next compositor can take it. The device stays open until release ().
 *
 * Needs only DRM_IOCTL_MODE_{CREATE,MAP}_DUMB, ADDFB and SETCRTC, which every driver with a display has, nvidia-open
 * (nvidia-drm modeset=1) included.
 */
namespace Afterimage {
    public class Scanout : Object {
        private class Output {
            public int fd;
            public uint32 crtc_id;
            public uint32 framebuffer;
            public uint32[] connectors;
            public Drm.ModeInfo mode;
            public bool shown;
            public bool master;
        }

        private Output[] outputs = {};
        private int[] fds = {};
        private uint poll_id = 0;
        public bool armed { get { return outputs.length > 0; } }

        public signal void shown_everywhere ();

        /**
         * Prepares one buffer per active CRTC from the picture that fits it best. Returns how many outputs were
         * prepared, 0 when none could be.
         */
        public int prepare (Painter.Frame[] frames) {
            var count = 0;
            for (var index = 0; index < 8; index++) {
                var node = "/dev/dri/card%d".printf (index);
                if (!FileUtils.test (node, FileTest.EXISTS)) {
                    continue;
                }

                var fd = Posix.open (node, Posix.O_RDWR | Posix.O_CLOEXEC);
                if (fd < 0) {
                    continue;
                }

                var before = count;
                var resources = Drm.get_resources (fd);
                if (resources != null) {
                    for (var i = 0; i < resources.count_crtcs; i++) {
                        if (prepare_crtc (fd, resources, resources.crtcs[i], frames)) {
                            count++;
                        }
                    }
                }

                if (count > before) {
                    fds += fd;
                } else {
                    Posix.close (fd);
                }
            }

            if (count > 0) {
                poll_id = Timeout.add (2, poll_master);
            }

            return count;
        }

        private bool prepare_crtc (int fd, Drm.Resources resources, uint32 crtc_id, Painter.Frame[] frames) {
            var crtc = Drm.get_crtc (fd, crtc_id);
            if (crtc == null || crtc.mode_valid == 0 || crtc.buffer_id == 0) {
                return false;
            }

            // The connectors that this CRTC feeds, through their encoders
            uint32[] connectors = {};
            for (var i = 0; i < resources.count_connectors; i++) {
                var connector = Drm.get_connector (fd, resources.connectors[i]);
                if (connector == null || connector.encoder_id == 0) {
                    continue;
                }

                var encoder = Drm.get_encoder (fd, connector.encoder_id);
                if (encoder != null && encoder.crtc_id == crtc_id) {
                    connectors += connector.connector_id;
                }
            }

            if (connectors.length == 0) {
                return false;
            }

            uint32 width = crtc.mode.hdisplay;
            uint32 height = crtc.mode.vdisplay;
            uint32 handle = 0, pitch = 0;
            uint64 size = 0, offset = 0;
            if (Drm.create_dumb_buffer (fd, width, height, 32, 0, out handle, out pitch, out size) != 0
                || Drm.map_dumb_buffer (fd, handle, out offset) != 0) {
                warning ("No dumb buffer for CRTC %u", crtc_id);
                return false;
            }

            uint32 framebuffer;
            if (Drm.add_fb (fd, width, height, 24, 32, pitch, handle, out framebuffer) != 0) {
                warning ("Cannot make a framebuffer for CRTC %u", crtc_id);
                return false;
            }

            void* mapped = Posix.mmap (null, (size_t) size, Posix.PROT_READ | Posix.PROT_WRITE, Posix.MAP_SHARED, fd, (Posix.off_t) offset);
            if (mapped == Posix.MAP_FAILED) {
                warning ("Cannot map the buffer for CRTC %u", crtc_id);
                return false;
            }

            var ok = draw ((uint8*) mapped, pitch, (int) width, (int) height, frames);
            Posix.munmap (mapped, (size_t) size);
            if (!ok) {
                return false;
            }

            outputs += new Output () {
                fd = fd, crtc_id = crtc_id, framebuffer = framebuffer, connectors = connectors, mode = crtc.mode
            };
            return true;
        }

        /**
         * The picture that has the shape of this output, scaled to it when the size is not exact. Cairo reads the PNG
         * itself: gdk-pixbuf would start a sandboxed loader, which cannot start inside this service's own sandbox.
         */
        private bool draw (uint8* mapped, uint32 pitch, int width, int height, Painter.Frame[] frames) {
            Cairo.ImageSurface? best = null;
            var best_distance = double.MAX;
            foreach (unowned var frame in frames) {
                var surface = new Cairo.ImageSurface.from_png (frame.path);
                if (surface.status () != Cairo.Status.SUCCESS || surface.get_width () <= 0 || surface.get_height () <= 0) {
                    warning ("Cannot read %s: %s", frame.path, surface.status ().to_string ());
                    continue;
                }

                var distance = Math.fabs (Math.log ((double) surface.get_width () / surface.get_height ()) - Math.log ((double) width / height))
                               + Math.fabs (Math.log ((double) surface.get_width () / width));
                if (distance < best_distance) {
                    best = surface;
                    best_distance = distance;
                }
            }

            if (best == null) {
                return false;
            }

            var target = new Cairo.ImageSurface (Cairo.Format.RGB24, width, height);
            var context = new Cairo.Context (target);
            if (best.get_width () != width || best.get_height () != height) {
                context.scale ((double) width / best.get_width (), (double) height / best.get_height ());
            }

            context.set_source_surface (best, 0, 0);
            context.paint ();
            target.flush ();

            // RGB24 is XRGB8888, exactly what the dumb buffer holds; both are native endian
            unowned uint8[] source = target.get_data ();
            var stride = target.get_stride ();
            for (var row = 0; row < height; row++) {
                Memory.copy (mapped + (size_t) row * pitch, (uint8*) source + (size_t) row * stride, (size_t) width * 4);
            }

            return true;
        }

        /** Master can be taken only once the compositor has let go of it: try until that is so */
        private bool poll_master () {
            var pending = 0;
            foreach (unowned var output in outputs) {
                if (output.shown) {
                    continue;
                }

                if (Drm.set_master (output.fd) == 0) {
                    Drm.set_crtc (output.fd, output.crtc_id, output.framebuffer, 0, 0, output.connectors, output.connectors.length, ref output.mode);
                    // Kept, so the console cannot be put back in between; let_go_of_master () is for the next compositor
                    output.master = true;
                    output.shown = true;
                } else {
                    pending++;
                }
            }

            if (pending == 0) {
                poll_id = 0;
                shown_everywhere ();
                return Source.REMOVE;
            }

            return Source.CONTINUE;
        }

        /** The next compositor needs master now. What is on screen stays on screen. */
        public void let_go_of_master () {
            foreach (unowned var output in outputs) {
                if (output.master) {
                    Drm.drop_master (output.fd);
                    output.master = false;
                }
            }
        }

        /** Lets go of the displays. Once nobody else has them open the kernel restores the console. */
        public void release () {
            if (poll_id != 0) {
                Source.remove (poll_id);
                poll_id = 0;
            }

            let_go_of_master ();
            foreach (var fd in fds) {
                Posix.close (fd);
            }

            fds = {};
            outputs = {};
        }
    }
}
