-- hints/compiler/mipspro.lua
-- SGI MIPSpro compiler suite hints

return {
    mipspro = {
        architecture = {"sgi-mips", "sgi-mips64"},
        ["compiler.drivers"] = {
            "/usr/bin/cc",
            "/usr/bin/c99",
            "/usr/bin/CC",
        },
        languages = {"ansi-c", "c89", "c99", "c++98", "c++03"},
        
        ["ansi-c.driver"] = "cc",
        ["c89.driver"] = "cc",
        ["c99.driver"] = "c99",    
        ["c++98.driver"] = "CC",
        ["c++03.driver"] = "CC",
        
        -- No .flags entries needed - the binary s the standard selector
        
        version_flag = "-v",
        inline_keyword = "__inline",
        warning_flags = "-fullwarn",
        shared_link_flags = "-shared",
        soname_flag = "-soname",
        uses_ranlib = "no",
        rpath_flag = "-rpath",  -- Note: may need both -rpath and -Wl,-rpath
        lib_order = "strict",
        pthreads = "yes",
        atomic_builtins = "no",
        thread_local = "no",
        pragmas = "yes",
        attributes = "no",  -- No GCC __attribute__ extensions
        zero_arrays = "no",  -- Arrays must not be zero length
        pic_flag = "-KPIC",
        pie_flag = "no",
        frame_pointers = "no",
        hardening_flags = "no",
        shared_suffix = ".so",
        static_suffix = ".a",
        
        -- ABI-specific flags
        ["abi.n32"] = "-n32",
        ["abi.o32"] = "-o32",
        ["abi.n64"] = "-64",
        
        -- Debug/optimization
        debug_flags = "-g",
        optimization_levels = {"-O0", "-O1", "-O2", "-O3"},
        
        -- MIPSpro-specific quirks
        requires_explicit_libs = "yes",  -- Must explicitly link -lm, etc.
        strict_ansi = "yes",  -- Very strict about standards compliance
    }
}
