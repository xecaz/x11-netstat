// xshim.c
#include <X11/Xlib.h>
#include <stdio.h>
#include <string.h>

int shim_get_window_size(Display *dpy, Window win, int *w, int *h) {
    XWindowAttributes a;
    if (!XGetWindowAttributes(dpy, win, &a)) return 0;
    *w = a.width;
    *h = a.height;
    return 1;
}

int shim_query_pointer(Display *dpy, Window win, int *x, int *y) {
    Window root, child;
    int root_x, root_y, win_x, win_y;
    unsigned int mask;
    if (!XQueryPointer(dpy, win, &root, &child, &root_x, &root_y, &win_x, &win_y, &mask))
        return 0;
    *x = win_x;
    *y = win_y;
    return 1;
}

// Writes netstat (or ss fallback) into buf, NUL-terminated.
// Returns number of bytes written (excluding the NUL).
int shim_netstat(char *buf, int buflen) {
    if (buflen <= 0) return 0;
    buf[0] = 0;

    const char *cmd =
        "sh -c '"
        "if command -v netstat >/dev/null 2>&1; then "
        "  netstat -tunap 2>/dev/null | head -n 60; "
        "else "
        "  ss -tunap 2>/dev/null | head -n 60; "
        "fi'";

    FILE *fp = popen(cmd, "r");
    if (!fp) {
        snprintf(buf, buflen, "Failed to run netstat/ss.");
        return (int)strlen(buf);
    }

    int n = 0;
    while (n < buflen - 1) {
        int c = fgetc(fp);
        if (c == EOF) break;
        buf[n++] = (char)c;
    }
    buf[n] = 0;

    pclose(fp);
    return n;
}
