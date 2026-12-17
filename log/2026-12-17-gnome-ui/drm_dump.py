import ctypes, os, mmap
libc = ctypes.CDLL('libc.so.6', use_errno=True)

class GetFb2(ctypes.Structure):
    _fields_ = [('fb_id', ctypes.c_uint32), ('width', ctypes.c_uint32),
                ('height', ctypes.c_uint32), ('pixel_format', ctypes.c_uint32),
                ('flags', ctypes.c_uint32), ('handles', ctypes.c_uint32 * 4),
                ('pitches', ctypes.c_uint32 * 4), ('offsets', ctypes.c_uint32 * 4),
                ('modifier', ctypes.c_uint64 * 4)]

class Prime(ctypes.Structure):
    _fields_ = [('handle', ctypes.c_uint32), ('flags', ctypes.c_uint32),
                ('fd', ctypes.c_int32)]

def ioctl(fd, req, arg):
    if libc.ioctl(fd, ctypes.c_ulong(req), ctypes.byref(arg)) < 0:
        e = ctypes.get_errno()
        raise OSError(e, os.strerror(e))

fd = os.open('/dev/dri/card0', os.O_RDWR)
g = GetFb2()
g.fb_id = int(os.environ.get('FB', '75'))
ioctl(fd, 0xc06464b6, g)          # DRM_IOCTL_MODE_GETFB2
print('fb', g.fb_id, g.width, 'x', g.height, 'fmt', hex(g.pixel_format),
      'pitches', list(g.pitches), 'handles', list(g.handles),
      'mods', [hex(m) for m in g.modifier])
p = Prime()
p.handle = g.handles[0]
p.flags = 2                        # O_RDWR
ioctl(fd, 0xc00c642e, p)           # DRM_IOCTL_PRIME_HANDLE_TO_FD
print('dmabuf fd', p.fd)
size = g.pitches[0] * g.height
m = mmap.mmap(p.fd, size, mmap.MAP_SHARED, mmap.PROT_READ)
data = m[:]
open('/tmp/shot.raw', 'wb').write(data)
print('wrote', len(data), 'offset', g.offsets[0])
