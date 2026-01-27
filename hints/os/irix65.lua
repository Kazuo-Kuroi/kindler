-- hints/os/irix65.lua
-- SGI IRIX 6.5.x operating system hints

return {
    irix65 = {
        posix = "yes",
        architectures = {"sgi-mips", "sgi-mips64"},
        compilers = {"mipspro", "gcc"},  -- native compiler first
        endian = "big",
        ["posix.2008"] = "no",
        thread_local = "no",
        abi_list = {"n32", "o32", "n64"},  -- default abi first
        ["n32.libloc"] = "/usr/lib32",
        ["o32.libloc"] = "/usr/lib",
        ["n64.libloc"] = "/usr/lib64",
        osvercommand = "uname -r",  -- only prints major version
        message = "This supports IRIX 6.5.21 and up.",
        include_path = "/usr/include",
        library_search_paths = {
            "/usr/lib",
            "/usr/lib32",
            "/usr/lib64",
            "/usr/local/lib",
            "/usr/nekoware/lib",  -- nekoware!
        },
        tmp_dir = "/tmp",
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