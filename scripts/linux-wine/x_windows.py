"""Lists the windows a display holds: the children of the X root window, with their class and their name.

    python -I scripts/linux-wine/x_windows.py

One line per window, `CLASS<TAB>NAME`, in the server's order; an empty field where the window sets none. This is the
check for a window Wine raised or did not — a prefix made without a window, a crash that opens no dialog — on a
display where no window manager runs (`xvfb-run`), where `xdotool` and `xwininfo` are not always installed and a
screenshot of the root shows nothing (measured 2026-12-01). Exits 1 with `no display` when `$DISPLAY` names none.

Standard library only: Xlib through ctypes. No game files, no Wine.
"""
import ctypes
import ctypes.util
import sys


# The two fields are pointers Xlib allocates, freed with XFree: c_void_p, not c_char_p, which ctypes would turn back
# into a pointer to a copy of the Python bytes and hand that to free (measured: `free(): invalid size`).
class XClassHint(ctypes.Structure):
    _fields_ = [("res_name", ctypes.c_void_p), ("res_class", ctypes.c_void_p)]


def load_xlib():
    path = ctypes.util.find_library("X11")
    if not path:
        sys.exit("no libX11")
    x = ctypes.CDLL(path)
    x.XOpenDisplay.argtypes = [ctypes.c_char_p]
    x.XOpenDisplay.restype = ctypes.c_void_p
    x.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
    x.XDefaultRootWindow.restype = ctypes.c_ulong
    x.XQueryTree.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong),
                             ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.POINTER(ctypes.c_ulong)),
                             ctypes.POINTER(ctypes.c_uint)]
    x.XQueryTree.restype = ctypes.c_int
    x.XGetClassHint.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(XClassHint)]
    x.XGetClassHint.restype = ctypes.c_int
    x.XFetchName.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_void_p)]
    x.XFetchName.restype = ctypes.c_int
    x.XFree.argtypes = [ctypes.c_void_p]
    return x


def text(pointer):
    return ctypes.string_at(pointer).decode("latin-1") if pointer else ""


def windows(x, display, window):
    root, parent = ctypes.c_ulong(), ctypes.c_ulong()
    children = ctypes.POINTER(ctypes.c_ulong)()
    count = ctypes.c_uint()
    if not x.XQueryTree(display, window, ctypes.byref(root), ctypes.byref(parent), ctypes.byref(children),
                        ctypes.byref(count)):
        return
    for index in range(count.value):
        child = children[index]
        hint = XClassHint()
        name = ctypes.c_void_p()
        klass = ""
        if x.XGetClassHint(display, child, ctypes.byref(hint)):
            klass = text(hint.res_class)
            if hint.res_name:
                x.XFree(hint.res_name)
            if hint.res_class:
                x.XFree(hint.res_class)
        label = ""
        if x.XFetchName(display, child, ctypes.byref(name)) and name:
            label = text(name)
            x.XFree(name)
        print(f"{klass}\t{label}")
    if count.value:
        x.XFree(children)


def main():
    x = load_xlib()
    display = x.XOpenDisplay(None)
    if not display:
        sys.exit("no display")
    windows(x, display, x.XDefaultRootWindow(display))
    return 0


if __name__ == "__main__":
    sys.exit(main())
