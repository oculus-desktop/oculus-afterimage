/* The few libdrm calls oculus-afterimage needs. libdrm ships no Vala binding. */
[CCode (cheader_filename = "xf86drm.h,xf86drmMode.h")]
namespace Drm {
    [CCode (cname = "drmModeModeInfo", has_type_id = false)]
    public struct ModeInfo {
        public uint32 clock;
        public uint16 hdisplay;
        public uint16 vdisplay;
        public uint32 vrefresh;
    }

    [CCode (cname = "drmModeRes", free_function = "drmModeFreeResources", has_type_id = false)]
    [Compact]
    public class Resources {
        public int count_crtcs;
        public uint32* crtcs;
        public int count_connectors;
        public uint32* connectors;
    }

    [CCode (cname = "drmModeCrtc", free_function = "drmModeFreeCrtc", has_type_id = false)]
    [Compact]
    public class Crtc {
        public uint32 crtc_id;
        public uint32 buffer_id;
        public int mode_valid;
        public ModeInfo mode;
    }

    [CCode (cname = "drmModeConnector", free_function = "drmModeFreeConnector", has_type_id = false)]
    [Compact]
    public class Connector {
        public uint32 connector_id;
        public uint32 encoder_id;
    }

    [CCode (cname = "drmModeEncoder", free_function = "drmModeFreeEncoder", has_type_id = false)]
    [Compact]
    public class Encoder {
        public uint32 encoder_id;
        public uint32 crtc_id;
    }

    [CCode (cname = "drmModeFB", free_function = "drmModeFreeFB", has_type_id = false)]
    [Compact]
    public class Framebuffer {
        public uint32 width;
        public uint32 height;
        public uint32 pitch;
        public uint32 bpp;
        public uint32 depth;
        public uint32 handle;
    }

    [CCode (cname = "drmModeGetFB")]
    public Framebuffer? get_fb (int fd, uint32 buffer_id);
    [CCode (cname = "drmModeGetResources")]
    public Resources? get_resources (int fd);
    [CCode (cname = "drmModeGetCrtc")]
    public Crtc? get_crtc (int fd, uint32 crtc_id);
    [CCode (cname = "drmModeGetConnector")]
    public Connector? get_connector (int fd, uint32 connector_id);
    [CCode (cname = "drmModeGetEncoder")]
    public Encoder? get_encoder (int fd, uint32 encoder_id);
    [CCode (cname = "drmModeSetCrtc")]
    public int set_crtc (int fd, uint32 crtc_id, uint32 buffer_id, uint32 x, uint32 y, uint32* connectors, int count, ref ModeInfo mode);
    [CCode (cname = "drmModeAddFB")]
    public int add_fb (int fd, uint32 width, uint32 height, uint8 depth, uint8 bpp, uint32 pitch, uint32 bo_handle, out uint32 buf_id);
    [CCode (cname = "drmModeCreateDumbBuffer")]
    public int create_dumb_buffer (int fd, uint32 width, uint32 height, uint32 bpp, uint32 flags, out uint32 handle, out uint32 pitch, out uint64 size);
    [CCode (cname = "drmModeMapDumbBuffer")]
    public int map_dumb_buffer (int fd, uint32 handle, out uint64 offset);
    [CCode (cname = "drmSetMaster")]
    public int set_master (int fd);
    [CCode (cname = "drmDropMaster")]
    public int drop_master (int fd);
}
