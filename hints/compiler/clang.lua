-- hints/compiler/clang.lua
-- LLVM Clang compiler hints

return {
    clang = {
        architecture = {"x86_64", "i686", "aarch64", "armv7l", "mips"},
        ["compiler.drivers"] = {
            "/usr/bin/clang",
            "/usr/local/bin/clang",
            "/opt/llvm/bin/clang",
        },
        languages = {"ansi-c", "c89", "c99", "c11", "c17", "c++98", "c++03", "c++11", "c++14", "c++17", "c++20"},
        
        ["ansi-c.driver"] = "clang",
        ["ansi-c.flags"] = "-std=c89",
        ["c89.driver"] = "clang",
        ["c89.flags"] = "-std=c89",
        ["c99.driver"] = "clang",
        ["c99.flags"] = "-std=c99",
        ["c11.driver"] = "clang",
        ["c11.flags"] = "-std=c11",
        ["c17.driver"] = "clang",
        ["c17.flags"] = "-std=c17",
        
        ["c++98.driver"] = "clang++",
        ["c++98.flags"] = "-std=c++98",
        ["c++03.driver"] = "clang++",
        ["c++03.flags"] = "-std=c++03",
        ["c++11.driver"] = "clang++",
        ["c++11.flags"] = "-std=c++11",
        ["c++14.driver"] = "clang++",
        ["c++14.flags"] = "-std=c++14",
        ["c++17.driver"] = "clang++",
        ["c++17.flags"] = "-std=c++17",
        ["c++20.driver"] = "clang++",
        ["c++20.flags"] = "-std=c++20",
        
        version_flag = "--version",
        warning_flags = "-Wall -Wextra",
        pic_flag = "-fPIC",
        pie_flag = "-fPIE",
        shared_link_flags = "-shared",
        soname_flag = "-Wl,-soname,",
        depfile_flags = "-MMD -MP",
        rpath_flag = "-Wl,-rpath,",
        uses_ranlib = "yes",
        atomic_builtins = "yes",
        thread_local = "yes",
        pragmas = "yes",
        attributes = "yes",
        zero_arrays = "yes",
        frame_pointers = "yes",
        hardening_flags = "-D_FORTIFY_SOURCE=2 -fstack-protector-strong",
        shared_suffix = ".so",
        static_suffix = ".a",
        
        debug_flags = "-g",
        optimization_levels = {"-O0", "-O1", "-O2", "-O3", "-Os", "-Oz"},
    }
}
