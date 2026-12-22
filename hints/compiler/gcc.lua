-- hints/compiler/gcc.lua
-- GNU Compiler Collection hints

return {
    gcc = {
        architecture = {"x86_64", "i686", "aarch64", "armv7l", "mips", "ppc64le"},
        ["compiler.drivers"] = {
            "/usr/bin/gcc",
            "/usr/local/bin/gcc",
            "/opt/gcc/bin/gcc",
        },
        languages = {"ansi-c", "c89", "c99", "c11", "c17", "c++98", "c++03", "c++11", "c++14", "c++17", "c++20"},
        
        -- GCC uses flags for language selection, not different binaries
        ["ansi-c.driver"] = "gcc",
        ["ansi-c.flags"] = "-std=c89 -ansi",
        ["c89.driver"] = "gcc",
        ["c89.flags"] = "-std=c89",
        ["c99.driver"] = "gcc",
        ["c99.flags"] = "-std=c99",
        ["c11.driver"] = "gcc",
        ["c11.flags"] = "-std=c11",
        ["c17.driver"] = "gcc",
        ["c17.flags"] = "-std=c17",
        
        ["c++98.driver"] = "g++",
        ["c++98.flags"] = "-std=c++98",
        ["c++03.driver"] = "g++",
        ["c++03.flags"] = "-std=c++03",
        ["c++11.driver"] = "g++",
        ["c++11.flags"] = "-std=c++11",
        ["c++14.driver"] = "g++",
        ["c++14.flags"] = "-std=c++14",
        ["c++17.driver"] = "g++",
        ["c++17.flags"] = "-std=c++17",
        ["c++20.driver"] = "g++",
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
        zero_arrays = "yes",  -- GCC allows zero-length arrays as extension
        frame_pointers = "yes",
        hardening_flags = "-D_FORTIFY_SOURCE=2 -fstack-protector-strong",
        shared_suffix = ".so",
        static_suffix = ".a",
        
        -- Debug flags
        debug_flags = "-g",
        optimization_levels = {"-O0", "-O1", "-O2", "-O3", "-Os", "-Ofast"},
    }
}
