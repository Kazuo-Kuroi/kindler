-- hints/os/linux.lua
-- Linux operating system hints

return {
    linux = {
        posix = "yes",
        architectures = {"x86_64", "i686", "aarch64", "armv7l"},
        compilers = {"gcc", "clang"},  -- gcc preferred (native)
        endian = "little",  -- most common, can be detected
        ["posix.2008"] = "yes",
        thread_local = "yes",
        include_path = "/usr/include",
        library_search_paths = {
            "/usr/lib",
            "/usr/lib64",
            "/usr/lib/x86_64-linux-gnu",  -- Debian/Ubuntu
            "/usr/lib/i386-linux-gnu",
            "/usr/local/lib",
            "/usr/local/lib64",
        },
        standard_libs = {"c", "m", "pthread", "dl", "rt"},
        rpath_support = "yes",
        headers = {
            "assert.h", "ctype.h", "errno.h", "float.h", "limits.h",
            "locale.h", "math.h", "setjmp.h", "signal.h", "stdarg.h",
            "stddef.h", "stdio.h", "stdlib.h", "string.h", "time.h",
            "unistd.h", "sys/types.h", "sys/stat.h", "fcntl.h",
            "pthread.h", "dlfcn.h",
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
            dl = {
                static = {"libdl.a"},
                shared = {"libdl.so"},
                link_flags = {"-ldl"},
            },
        },
    }
}
