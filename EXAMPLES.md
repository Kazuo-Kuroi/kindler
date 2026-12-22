# Kindler Examples

This document provides real-world examples of Kindler project files for various use cases.

---

## Table of Contents

1. [Minimal Hello World](#minimal-hello-world)
2. [Simple Utility with Dependencies](#simple-utility-with-dependencies)
3. [Static Library](#static-library)
4. [Shared Library](#shared-library)
5. [Cross-Platform Application](#cross-platform-application)
6. [Using config.h Generation](#using-configh-generation)
7. [Multi-Configuration Builds](#multi-configuration-builds)
8. [IRIX-Specific Project](#irix-specific-project)
9. [C++ Project](#c-project)
10. [Complete Example: Network Tool](#complete-example-network-tool)
11. [Library, Program and Options](#library-program-and-options)

---

## Minimal Hello World

The absolute minimum required to build a C program.

**`hello.kindler`:**
```ucl
project {
    name = "hello";
    lang = "c99";
}

build {
    sources = ["hello.c"];
}
```

**`hello.c`:**
```c
#include <stdio.h>

int main(void) {
    printf("Hello, Kindler!\n");
    return 0;
}
```

**Build:**
```bash
kindler.lua generate
make
./hello
```

**Generated Makefile highlights:**
- Compiler selected from bootstrap cache
- `-std=c99` flag added automatically (GCC/Clang) or `c99` binary used (MIPSpro)
- Default `-O2` optimization for release build

---

## Simple Utility with Dependencies

A command-line tool that uses standard libraries.

**`calc.kindler`:**
```ucl
project {
    name = "calc";
    lang = "c99";
    version = "1.0.0";
    export-default = "make";
}

dependencies {
    requires = ["m"];  # math library
}

build {
    sources = ["calc.c"];
}
```

**`calc.c`:**
```c
#include <stdio.h>
#include <stdlib.h>
#include <math.h>

int main(int argc, char *argv[]) {
    if (argc != 2) {
        fprintf(stderr, "Usage: %s <number>\n", argv[0]);
        return 1;
    }
    
    double x = atof(argv[1]);
    printf("sqrt(%g) = %g\n", x, sqrt(x));
    return 0;
}
```

**Notes:**
- The `m` dependency is resolved via OS hints on all platforms
- No need to manually specify `-lm`

---

## Static Library

Creating a reusable static library.

**`libutils.kindler`:**
```ucl
project {
    name = "libutils";
    lang = "c11";
    version = "2.0.0";
    export-default = "make";
}

build {
    sources = ["string_utils.c", "file_utils.c", "math_utils.c"];
    output = "libutils.a";
    type = "static";
    includes = ["include/"];
    defines = ["UTILS_VERSION=2.0"];
}

install {
    prefix = "/usr/local";
    includedir = "include";
}
```

**Project structure:**
```
libutils/
├── libutils.kindler
├── include/
│   └── utils.h
├── string_utils.c
├── file_utils.c
└── math_utils.c
```

**Build and install:**
```bash
kindler.lua generate
make
sudo make install
```

**Install locations:**
- Binary: `/usr/local/lib/libutils.a` (or `lib32`/`lib64` based on OS)
- Headers: `/usr/local/include/utils.h`

---

## Shared Library

Creating a shared library with proper versioning.

**`libfoo.kindler`:**
```ucl
project {
    name = "libfoo";
    lang = "c99";
    version = "1.5.0";
    export-default = "make";
}

dependencies {
    requires = ["pthread"];
}

build {
    sources = ["foo.c", "foo_internal.c"];
    output = "libfoo.so.1.5.0";
    type = "shared";
    includes = ["include/"];
    defines = ["FOO_BUILD_SHARED"];
}

config {
    debug {
        cflags = ["-g", "-O0", "-fPIC"];
        defines = ["DEBUG"];
    };
    release {
        cflags = ["-O2", "-fPIC"];
        defines = ["NDEBUG"];
    };
}

install {
    prefix = "/usr/local";
    includedir = "include";
}
```

**Notes:**
- `-fPIC` (Position Independent Code) is required for shared libraries on most platforms
- MIPSpro uses `-KPIC` instead (handled automatically by compiler hints)
- Version number in output filename is conventional for shared libraries

---

## Cross-Platform Application

A project that builds correctly on Linux, BSD, and IRIX.

**`xapp.kindler`:**
```ucl
project {
    name = "xapp";
    lang = "c99";
    version = "1.0.0";
    description = "Cross-platform file utility";
    export-default = "any";
}

dependencies {
    requires = ["pthread"];
    prefer = "any";
}

build {
    sources = [
        "main.c",
        "platform.c",
        "fileops.c"
    ];
    includes = ["src/"];
}

config {
    debug {
        cflags = ["-g", "-O0"];
        defines = ["DEBUG", "VERBOSE"];
    };
    release {
        cflags = ["-O2"];
        defines = ["NDEBUG"];
        ldflags = ["-s"];
    };
}

config-header {
    output = "config.h";
    platform = "auto";
    
    check-headers = [
        "unistd.h",
        "sys/stat.h",
        "dirent.h"
    ];
    
    check-functions = [
        "strlcpy",
        "realpath"
    ];
    
    defines = [
        "VERSION=\"1.0.0\""
    ];
}

install {
    prefix = "/usr/local";
    mandir = "share/man/man1";
}
```

**`platform.c` example:**
```c
#include "config.h"
#include <string.h>

void safe_string_copy(char *dst, const char *src, size_t size) {
#ifdef HAVE_STRLCPY
    strlcpy(dst, src, size);
#else
    strncpy(dst, src, size - 1);
    dst[size - 1] = '\0';
#endif
}
```

**Testing on multiple platforms:**
```bash
# On Linux
kindler.lua generate
make

# On IRIX
kindler.lua generate
make

# On NetBSD
kindler.lua generate
make
```

Each platform will:
- Use the appropriate compiler (gcc/clang/mipspro)
- Generate the correct `config.h` with platform-specific defines
- Link against platform libraries correctly

---

## Using config.h Generation

Comprehensive example of capability detection.

**`portable.kindler`:**
```ucl
project {
    name = "portable";
    lang = "c99";
}

build {
    sources = ["main.c", "compat.c"];
}

config-header {
    output = "config.h";
    platform = "auto";
    
    # Check for headers
    check-headers = [
        "unistd.h",
        "sys/types.h",
        "sys/stat.h",
        "fcntl.h",
        "endian.h",
        "sys/endian.h"
    ];
    
    # Check for functions
    check-functions = [
        "strlcpy",
        "strlcat",
        "arc4random",
        "getopt_long",
        "realpath"
    ];
    
    # Check for types
    check-types = [
        "uint64_t",
        "ssize_t",
        "socklen_t"
    ];
    
    # Manual defines
    defines = [
        "VERSION=\"1.0.0\"",
        "PROGRAM_NAME=\"portable\"",
        "DEFAULT_BUFSIZE=8192"
    ];
}
```

**Generated `config.h` (Linux example):**
```c
/* Generated by Kindler - DO NOT EDIT */
#ifndef CONFIG_H
#define CONFIG_H

/* Platform */
#define OS_LINUX 1
#define ARCH_X86_64 1

/* Headers */
#define HAVE_UNISTD_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_SYS_STAT_H 1
#define HAVE_FCNTL_H 1
#define HAVE_ENDIAN_H 1
/* #undef HAVE_SYS_ENDIAN_H */

/* Functions */
/* #undef HAVE_STRLCPY */
/* #undef HAVE_STRLCAT */
#define HAVE_ARC4RANDOM 1
#define HAVE_GETOPT_LONG 1
#define HAVE_REALPATH 1

/* Types */
#define HAVE_UINT64_T 1
#define HAVE_SSIZE_T 1
#define HAVE_SOCKLEN_T 1

/* Project defines */
#define VERSION "1.0.0"
#define PROGRAM_NAME "portable"
#define DEFAULT_BUFSIZE 8192

#endif /* CONFIG_H */
```

**`compat.c` using config.h:**
```c
#include "config.h"
#include <string.h>

#ifndef HAVE_STRLCPY
size_t strlcpy(char *dst, const char *src, size_t size) {
    size_t len = strlen(src);
    if (size > 0) {
        size_t copy_len = (len >= size) ? size - 1 : len;
        memcpy(dst, src, copy_len);
        dst[copy_len] = '\0';
    }
    return len;
}
#endif
```

---

## Multi-Configuration Builds

Using multiple build configurations.

**`multiconf.kindler`:**
```ucl
project {
    name = "multiconf";
    lang = "c99";
}

build {
    sources = ["main.c"];
}

config {
    debug {
        cflags = ["-g", "-O0", "-Wall", "-Wextra", "-Wpedantic"];
        defines = ["DEBUG", "VERBOSE_LOGGING"];
    };
    
    release {
        cflags = ["-O2", "-Wall"];
        defines = ["NDEBUG"];
        ldflags = ["-s"];
    };
    
    profile {
        cflags = ["-O2", "-pg", "-Wall"];
        defines = ["PROFILE"];
        ldflags = ["-pg"];
    };
    
    sanitize {
        cflags = ["-g", "-O1", "-fsanitize=address", "-fsanitize=undefined"];
        defines = ["DEBUG"];
        ldflags = ["-fsanitize=address", "-fsanitize=undefined"];
    };
}
```

**Building specific configs:**
```bash
# Debug build
kindler.lua generate --config=debug
make

# Release build
kindler.lua generate --config=release
make clean && make

# Profile build
kindler.lua generate --config=profile
make clean && make

# Generate all at once
kindler.lua generate --all-configs
make -f Makefile.debug
make -f Makefile.release
make -f Makefile.profile
```

---

## IRIX-Specific Project

A project that takes advantage of IRIX-specific features.

**`irixapp.kindler`:**
```ucl
project {
    name = "irixapp";
    lang = "c99";
    compiler = "mipspro";  # Force MIPSpro compiler
}

dependencies {
    requires = ["pthread", "m"];
}

build {
    sources = ["main.c", "sgi_specific.c"];
    abi = "n32";  # Explicitly use n32 ABI
}

config {
    debug {
        cflags = ["-g", "-O0", "-fullwarn"];
        defines = ["DEBUG"];
    };
    release {
        cflags = ["-O3", "-OPT:Olimit=0", "-fullwarn"];
        defines = ["NDEBUG"];
    };
}

install {
    prefix = "/usr/nekoware";
}
```

**Notes:**
- Forces MIPSpro compiler (even if GCC is available)
- Uses n32 ABI explicitly
- Uses MIPSpro-specific optimization flags (`-OPT:Olimit=0`)
- Installs to `/usr/nekoware` (standard for IRIX third-party software)
- Generated Makefile will use `lib32` for library installation

---

## C++ Project

Building a C++ application.

**`cppapp.kindler`:**
```ucl
project {
    name = "cppapp";
    lang = "c++11";
    version = "2.0.0";
    export-default = "make";
}

dependencies {
    requires = ["pthread"];
}

build {
    sources = [
        "main.cpp",
        "application.cpp",
        "config.cpp",
        "logger.cpp"
    ];
    includes = ["include/"];
    defines = ["APP_VERSION=2.0"];
}

config {
    debug {
        cflags = ["-g", "-O0", "-Wall", "-Wextra"];
        defines = ["DEBUG"];
    };
    release {
        cflags = ["-O2", "-Wall"];
        defines = ["NDEBUG"];
        ldflags = ["-s"];
    };
}

install {
    prefix = "/opt/cppapp";
}
```

**Notes:**
- For GCC/Clang: uses `g++`/`clang++` with `-std=c++11`
- For MIPSpro: uses `CC` compiler (C++ binary)
- Makefile automatically includes `.cpp` suffix rules

---

## Complete Example: Network Tool

A realistic, complete project demonstrating all features.

**`netcat.kindler`:**
```ucl
project {
    name = "netcat";
    lang = "c99";
    version = "3.0.0";
    description = "Simple network utility";
    export-default = "make";
}

dependencies {
    requires = ["pthread"];
    prefer = "static";
}

build {
    sources = [
        "main.c",
        "network.c",
        "protocol.c",
        "options.c",
        "util.c"
    ];
    includes = ["src/"];
    defines = ["_POSIX_C_SOURCE=200809L"];
}

config {
    debug {
        cflags = ["-g", "-O0", "-Wall", "-Wextra"];
        defines = ["DEBUG", "VERBOSE"];
    };
    
    release {
        cflags = ["-O2", "-Wall"];
        defines = ["NDEBUG"];
        ldflags = ["-s"];
    };
}

config-header {
    output = "config.h";
    platform = "auto";
    
    check-headers = [
        "unistd.h",
        "sys/socket.h",
        "netinet/in.h",
        "arpa/inet.h",
        "poll.h",
        "sys/select.h"
    ];
    
    check-functions = [
        "poll",
        "select",
        "strlcpy",
        "getaddrinfo"
    ];
    
    check-types = [
        "socklen_t",
        "struct sockaddr_storage"
    ];
    
    defines = [
        "VERSION=\"3.0.0\"",
        "PROGRAM_NAME=\"netcat\"",
        "DEFAULT_TIMEOUT=30"
    ];
}

install {
    prefix = "/usr/local";
    mandir = "share/man/man1";
}
```

**Project structure:**
```
netcat/
├── netcat.kindler
├── src/
│   ├── main.c
│   ├── network.c
│   ├── protocol.c
│   ├── options.c
│   ├── util.c
│   ├── network.h
│   ├── protocol.h
│   ├── options.h
│   └── util.h
└── doc/
    └── netcat.1
```

**Build workflow:**
```bash
# Generate config.h and Makefile
kindler.lua generate

# Build debug version
kindler.lua generate --config=debug
make

# Test
./netcat localhost 8080

# Build release version
kindler.lua generate --config=release
make clean && make

# Install
sudo make install

# Result:
# - Binary: /usr/local/bin/netcat
# - Man page: /usr/local/share/man/man1/netcat.1
```

**Cross-platform testing:**
```bash
# Linux
./netcat -l 8080

# IRIX (with MIPSpro)
kindler.lua generate
make
./netcat -l 8080

# NetBSD
kindler.lua generate
make
./netcat -l 8080
```

All three platforms will build correctly with appropriate:
- Compiler selection (gcc/clang/mipspro)
- Network headers (`poll` vs `select` detection)
- String functions (`strlcpy` presence/absence)
- Socket type detection

---

## Tips and Best Practices

### Project File Organization

**Good:**
```
myproject/
├── myproject.kindler
├── src/
│   └── *.c
├── include/
│   └── *.h
└── doc/
```

**Also Good:**
```
myproject/
├── project.kindler
├── *.c
└── *.h
```

### Dependency Management

**Prefer pkgconf-available libraries:**
```ucl
dependencies {
    requires = ["zlib", "libcurl", "sqlite3"];
}
```

**For system libraries, use OS hints:**
```ucl
dependencies {
    requires = ["pthread", "m", "dl"];
}
```

### Config.h Best Practices

**Check functions, not implementations:**
```ucl
check-functions = ["strlcpy"];  # Good
# Don't hardcode: defines = ["HAVE_STRLCPY"];  # Bad
```

**Check headers that vary:**
```ucl
check-headers = [
    "endian.h",      # Linux
    "sys/endian.h"   # BSD
];
```

### Multi-Platform Flags

**Use compiler hints, don't hardcode:**
```ucl
# Good: Let Kindler handle it
config {
    release {
        cflags = ["-O2"];
    };
}

# Bad: GCC-specific flags
config {
    release {
        cflags = ["-O2", "-march=native"];  # Won't work on MIPSpro
    };
}
```

### Installation Paths

**Use standard prefix:**
```ucl
install {
    prefix = "/usr/local";  # Standard
}
```

**For distribution-specific:**
```ucl
install {
    prefix = "/usr/nekoware";  # IRIX
    # prefix = "/opt/myapp";  # Vendor software
}
```

---

## Library, Program and Options

A library and a program that uses it, with a build option and a different event loop on each system.

**`echod.kindler`:**
```ucl
project {
    name = "echod";
    lang = "c99";
    version = "1.0.0";
}

options {
    stats { type = "bool"; default = false; description = "Count connections"; }
}

target "loop" {
    type = "static";
    sources = ["loop.c"];
    public-includes = ["include"];

    switch "os" {
        linux { sources = ["loop_epoll.c"]; }
        "freebsd | netbsd" { sources = ["loop_kqueue.c"]; }
        default { sources = ["loop_poll.c"]; }
    }
}

target "echod" {
    sources = ["main.c"];
    links = ["loop"];
    defines = ["VERSION=\"${project.version}\""];

    when "option.stats" {
        sources = ["stats.c"];
        defines = ["WITH_STATS"];
    }
}

install {
    prefix = "/usr/local";
}
```

**Build:**
```bash
kindler.lua generate -Dstats=on
make
```

---

## Troubleshooting Examples

### Example Won't Build

**Problem:** Missing dependencies
```
Error: dependency not found: zlib
```

**Solution:** Install the library or check if pkgconf is installed:
```bash
# Check if library exists
ls /usr/lib/libz*
ls /usr/local/lib/libz*

# Check pkgconf
pkgconf --modversion zlib

# If missing, install
sudo apt install zlib1g-dev  # Debian/Ubuntu
pkg install zlib             # FreeBSD/NetBSD
```

### Cross-Platform Build Fails

**Problem:** Platform-specific code not wrapped
```c
#include <endian.h>  // Doesn't exist on BSD
```

**Solution:** Use config.h:
```c
#include "config.h"

#ifdef HAVE_ENDIAN_H
#include <endian.h>
#elif defined(HAVE_SYS_ENDIAN_H)
#include <sys/endian.h>
#endif
```

### IRIX ABI Mismatch

**Problem:** Linking errors on IRIX
```
ld32: FATAL 12: Expecting n32 objects: libfoo.a is o32
```

**Solution:** Explicitly set ABI:
```ucl
build {
    abi = "n32";
}
```

Or rebuild dependencies with matching ABI.

---

For more information, see the [README.md](README.md) and visit [setsunasoftware.com/kindler](http://setsunasoftware.com/kindler/).
