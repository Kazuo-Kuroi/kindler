-- hints/os/freebsd.lua
-- FreeBSD operating system hints
-- EXPERIMENTAL UNTESTED

return {
    freebsd = {
        posix = "yes",
        architectures = {"x86_64", "i386", "aarch64", "arm", "riscv64"},
        compilers = {"clang", "gcc"},  -- clang is base system compiler
        endian = "little",
        ["posix.2008"] = "yes",
        thread_local = "yes",
        include_path = "/usr/include",
        library_search_paths = {
            "/usr/lib",
            "/usr/local/lib",
            "/lib",
        },
        standard_libs = {"c", "m", "pthread"},
        rpath_support = "yes",
        headers = {
            "assert.h", "ctype.h", "errno.h", "float.h", "limits.h",
            "locale.h", "math.h", "setjmp.h", "signal.h", "stdarg.h",
            "stddef.h", "stdio.h", "stdlib.h", "string.h", "time.h",
            "unistd.h", "sys/types.h", "sys/stat.h", "fcntl.h",
            "pthread.h",
        },
        library_mappings = {
            pthread = {
                static = {"libpthread.a"},
                shared = {"libpthread.so"},
                link_flags = {"-lpthread"},
            },
            m = {
                static = {"libm.a"},
                shared = {"libm.so"},
                link_flags = {"-lm"},
            },
            c = {
                static = {"libc.a"},
                shared = {"libc.so"},
                link_flags = {"-lc"},
            },
        },
    }
}
