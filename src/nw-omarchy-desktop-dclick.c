/* nw-omarchy-desktop-dclick — run a command on a double left-click over
 * the desktop.
 *
 * bspwm offers no way to bind mouse clicks on the empty desktop, and
 * xbindkeys has no plain-text double-click syntax. Selecting ButtonPress
 * on the root window is rejected by this X server (BadAccess), and modern
 * bspwm (>= 0.9.10) puts a per-output desktop window
 * (_NET_WM_WINDOW_TYPE_DESKTOP, WM_CLASS "root"/"Bspwm") over the root
 * anyway, so empty-desktop clicks land on that window. This listener
 * selects ButtonPress on the desktop window (falling back to its own
 * InputOnly window covering the screen, lowered to the bottom of the
 * stack, if no desktop window exists). Clicks on real windows never
 * reach it. Two Button1 presses within 400 ms and 30 px apart count as a
 * double-click and run argv[1] via system().
 *
 * Build: cc -O2 -o nw-omarchy-desktop-dclick nw-omarchy-desktop-dclick.c -lX11
 * Usage: nw-omarchy-desktop-dclick <command>
 */
#include <X11/Xlib.h>
#include <X11/Xatom.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/wait.h>

static int got_error = 0;

static int xerr(Display *d, XErrorEvent *e)
{
    char buf[128];
    XGetErrorText(d, e->error_code, buf, sizeof buf);
    fprintf(stderr, "dclick: X error %s req=%d resid=0x%lx\n",
            buf, e->request_code, e->resourceid);
    got_error = 1;
    return 0;
}

static long now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long)ts.tv_sec * 1000L + ts.tv_nsec / 1000000L;
}

/* Find bspwm's desktop window: a child of root carrying
 * _NET_WM_WINDOW_TYPE_DESKTOP. Returns 0 when there is none. */
static Window find_desktop_window(Display *dpy, Window root)
{
    static const char name_type[] = "_NET_WM_WINDOW_TYPE";
    static const char name_desk[] = "_NET_WM_WINDOW_TYPE_DESKTOP";
    Atom type;
    int fmt;
    unsigned long n, extra;
    unsigned char *data = NULL;
    Window r, parent, *children = NULL;
    unsigned int nchildren, i;
    Window found = 0;
    Atom at_type = XInternAtom(dpy, name_type, False);
    Atom at_desk = XInternAtom(dpy, name_desk, False);

    if (!XQueryTree(dpy, root, &r, &parent, &children, &nchildren))
        return 0;
    for (i = 0; i < nchildren && !found; i++) {
        if (XGetWindowProperty(dpy, children[i], at_type, 0, 1, False,
                               XA_ATOM, &type, &fmt, &n, &extra,
                               &data) == Success && data && n > 0) {
            if (((Atom *)data)[0] == at_desk)
                found = children[i];
        }
        if (data)
            XFree(data);
        data = NULL;
    }
    if (children)
        XFree(children);
    return found;
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        fprintf(stderr, "usage: %s <command>\n", argv[0]);
        return 2;
    }

    Display *dpy = XOpenDisplay(NULL);
    if (!dpy)
        return 1;
    XSetErrorHandler(xerr);

    int scn = DefaultScreen(dpy);
    Window root = RootWindow(dpy, scn);
    int W = DisplayWidth(dpy, scn), H = DisplayHeight(dpy, scn);
    Window dw = find_desktop_window(dpy, root);

    if (dw) {
        fprintf(stderr, "dclick: using desktop window 0x%lx\n", dw);
    } else {
        /* No desktop window: cover the screen with our own InputOnly
         * window, parked at the bottom of the stack. */
        XSetWindowAttributes wa;
        memset(&wa, 0, sizeof wa);
        wa.override_redirect = True;
        dw = XCreateWindow(dpy, root, 0, 0, W, H, 0, 0,
                           InputOnly, CopyFromParent,
                           CWOverrideRedirect, &wa);
        XSelectInput(dpy, dw, ButtonPressMask);
        XLowerWindow(dpy, dw);
        XMapWindow(dpy, dw);
    }
    XSelectInput(dpy, dw, ButtonPressMask);
    XSync(dpy, False);
    if (got_error) {
        fprintf(stderr, "dclick: window setup failed\n");
        return 3;
    }

    XEvent ev;
    long last_time = 0;
    int last_x = -1000, last_y = -1000;

    for (;;) {
        XNextEvent(dpy, &ev);
        if (ev.type != ButtonPress || ev.xbutton.button != Button1)
            continue;

        long now = now_ms();
        int dx = ev.xbutton.x_root - last_x, dy = ev.xbutton.y_root - last_y;
        if (last_time && now - last_time < 400 && dx * dx + dy * dy < 900) {
            if (fork() == 0) {
                setsid();
                system(argv[1]);
                _exit(0);
            }
            last_time = 0; /* consume: a triple click does not refire */
        } else {
            last_time = now;
            last_x = ev.xbutton.x_root;
            last_y = ev.xbutton.y_root;
        }
    }
    return 0;
}