# Kindler Build System

A declarative, cached, bootstrapped build system developed primarily for UNIX-like platforms.

Kindler generates Makefiles and Ninja files from simple project descriptions, leveraging platform-specific knowledge to produce correct builds across Linux, BSD, IRIX, and Solaris-patterned systems.

## Features

* **Purely Declarative Syntax**: UCL-based project files. No scripting required.
* **Conditionals**: `when` and `switch` blocks on OS, architecture, compiler and your own options
* **Multiple Targets**: Libraries and programs that link to each other in one file
* **Import**: Converts basic Meson and CMake projects
* **Portable**: Supports GNU/Linux, FreeBSD, NetBSD, IRIX, and open to supporting more
* **Cached**: One-time bootstrap per system
* **Generator-based**: Outputs to Make/Ninja, doesn't reinvent the wheel
* **Non-blocking**: Provides verbose warnings and diagnostics; never prevents experimental builds

## Requirements

* Lua 5.1+ (5.1, 5.2, 5.3, or 5.4)
* POSIX shell and utilities (`sh`, `uname`, `mkdir`, `test`)
* Make or Ninja (for building generated files)
* pkgconf 0.9.6+ (recommended for dependency detection)
## Quick Start

### 1. Bootstrap Your System
Kindler needs to detect your OS and compilers once per machine:

```bash
./kindler.lua bootstrap
```

This will:
- Detect your operating system and architecture
- Find available compilers (GCC, Clang, MIPSpro, etc.)
- Cache system information for future use

**Example output:**
```
=== Kindler Bootstrap ===

Detecting operating system...
Detected: Linux 6.1.0 (x86_64)
Is this correct? [Y/n]: y

Scanning for compilers...
Found compilers:
  1) gcc 11.4.0 (/usr/bin/gcc)
  2) clang 14.0.0 (/usr/bin/clang)

Select default compiler [1]: 1

Bootstrap complete!
Cache written: ~/.config/kindler/cache/hostname.lua
```

### 2. Create a Project File

Create `myapp.kindler`:

```ucl
project {
    name = "myapp";
    lang = "c99";
    version = "1.0.0";
    export-default = "make";
}

dependencies {
    requires = ["zlib", "pthread"];
    prefer = "static";
}

build {
    sources = ["main.c", "util.c", "parser.c"];
    output = "myapp";
    type = "executable";
}

config {
    debug {
        cflags = ["-g", "-O0"];
        defines = ["DEBUG"];
    };
    release {
        cflags = ["-O2"];
        defines = ["NDEBUG"];
    };
}

install {
    prefix = "/usr/local";
}
```

### 3. Generate Build Files

```bash
kindler.lua generate
```

This creates a `Makefile` (or `build.ninja` depending on your `export-default`).

### 4. Build

```bash
make
```

### 5. Install (Optional)

```bash
make install
```

Or with custom prefix:

```bash
make install PREFIX=/opt/myapp
```

---

## Project File Format

Kindler uses UCL (Universal Configuration Language) for project files. Files use the `.kindler` extension.

### Required Sections

#### `project`
```ucl
project {
    name = "myapp";              # REQUIRED: project name
    lang = "c99";                # REQUIRED: language standard
    version = "1.0.0";           # OPTIONAL: version string
    export-default = "make";     # OPTIONAL: make|gmake|ninja|any
    compiler = "gcc";            # OPTIONAL: override default compiler
}
```

**Supported languages:**
- C: `c89`, `ansi-c`, `c99`, `c11`, `c17`
- C++: `c++98`, `c++03`, `c++11`, `c++14`, `c++17`, `c++20`
- Either with GNU extensions: `gnu99`, `gnu11`, `gnu++17` and so on. Compilers without them (MIPSpro) use the plain standard.

In a C++ project, set `c-lang = "c99";` to compile the `.c` files as C. Without it they are compiled as C++.

#### `build`
```ucl
build {
    sources = ["main.c", "util.c"];  # REQUIRED: source files
    output = "myapp";                # OPTIONAL: defaults to project.name
    type = "executable";             # OPTIONAL: executable|static|shared
    abi = "n32";                     # OPTIONAL: IRIX-specific (n32|o32|n64)
    includes = ["include/"];         # OPTIONAL: additional include dirs
    defines = ["ENABLE_FEATURE"];    # OPTIONAL: preprocessor defines
}
```

#### `target`
A project with more than one output uses `target` blocks in place of a single `build`:

```ucl
build {                               # OPTIONAL: settings shared by every target
    defines = ["_POSIX_C_SOURCE=200809L"];
}

target "core" {
    type = "static";                  # executable|static|shared|interface
    sources = ["core.c"];
    public-includes = ["include"];    # used here and by whatever links to core
    public-defines = ["USE_CORE"];
    requires = ["m"];                 # external libraries for this target
}

target "app" {
    sources = ["main.c"];
    links = ["core"];                 # other targets in this file
    install = true;                   # OPTIONAL: false to leave it out of install
}
```

Targets also accept `output`, `includes`, `defines`, `cflags`, `ldflags`, `abi`, `lang` and `c-lang`. The output defaults to `app`, `libcore.a` or `libcore.so`. Linking to a static library brings in what it links and requires. An `interface` target has no sources and only passes its public settings on. Objects go in `kindler-obj/<config>/<target>/`.

### Conditionals

#### `options`
Switches the person building can set:

```ucl
options {
    tls { type = "bool"; default = true; description = "Encrypted connections"; }
    backend { type = "choice"; choices = ["auto", "epoll", "kqueue"]; default = "auto"; }
    motd { type = "string"; default = "hello"; }
}
```

```bash
kindler.lua options                                # list them
kindler.lua generate -Dtls=off -Dbackend=epoll
```

#### `when`
Applies its contents if the condition holds. It can appear inside any section, or at the top level around whole sections:

```ucl
build {
    sources = ["main.c"];
    when "os == linux" {
        sources = ["epoll.c"];
    }
    when "compiler == gcc and compiler.version >= 12" {
        cflags = ["-fanalyzer"];
    }
}

when "option.tls" {
    dependencies { requires = ["openssl"]; }
    build { sources = ["tls.c"]; }
}
```

#### `switch`
Picks one case. `|` separates alternatives:

```ucl
build {
    switch "os" {
        linux { sources = ["epoll.c"]; }
        "freebsd | netbsd" { sources = ["kqueue.c"]; }
        default { sources = ["poll.c"]; }
    }
}
```

**What is merged:** lists are appended, single values are replaced, and blocks apply in the order they are written. A conditional can add but not remove.

**Facts:**

| Fact | Values |
|------|--------|
| `os` | `linux`, `freebsd`, `netbsd`, `irix`, ... |
| `family` | `unix`, `windows` |
| `arch` | `x86_64`, `x86`, `aarch64`, `arm`, `mips`, ... (`amd64`, `i686` and the like are understood) |
| `compiler` | `gcc`, `clang`, `mipspro` |
| `os.version`, `compiler.version` | compare with `<`, `<=`, `>`, `>=` |
| `option.<name>` | the option's value; a `bool` option stands alone |

**Operators:** `==`, `!=`, `<`, `<=`, `>`, `>=`, `in [a, b]`, `not in [a, b]`, `and`, `or`, `not`, parentheses.

There are no variables, loops or functions. Every condition is checked on every system, including branches that are not taken, so a misspelled option is an error everywhere and not just on the platform it was meant for.

Strings can refer to `${option.<name>}`, `${project.name}`, `${project.version}` and the facts above: `defines = ["VERSION=\"${project.version}\""];`

### Optional Sections

#### `dependencies`
```ucl
dependencies {
    requires = ["zlib >= 1.2.0", "pthread"];  # Libraries with optional versions
    prefer = "static";                        # static|shared|any
    link-order = ["pthread", "zlib"];         # Override link order if needed
}
```

Kindler resolves dependencies using:
1. pkgconf (preferred)
2. OS-specific library hints
3. Generic library search in standard paths

#### `config`
```ucl
config {
    debug {
        cflags = ["-g", "-O0"];
        defines = ["DEBUG"];
        ldflags = [];
    };
    release {
        cflags = ["-O2"];
        defines = ["NDEBUG"];
        ldflags = ["-s"];
    };
}
```

If omitted, only a `release` configuration with `-O2` is generated.

**Generate specific config:**
```bash
kindler.lua generate --config=debug
```

**Generate all configs:**
```bash
kindler.lua generate --all-configs
# Creates: Makefile.debug, Makefile.release
```

#### `install`
```ucl
install {
    prefix = "/usr/local";           # REQUIRED if install section exists
    bindir = "bin";                  # OPTIONAL: relative to prefix
    includedir = "include";          # OPTIONAL: relative to prefix
    mandir = "share/man";            # OPTIONAL: relative to prefix
    datadir = "share";               # OPTIONAL: relative to prefix
    libexecdir = "libexec";          # OPTIONAL: relative to prefix
}
```

**Note:** The `libdir` is **never** manually specified. It's automatically determined from OS hints based on the target ABI:
- Linux x86_64: `lib64` or `lib/x86_64-linux-gnu` (distro-dependent)
- IRIX n32: `lib32`
- NetBSD/FreeBSD: `lib`

This ensures libraries are installed in the correct location for each platform.

#### `config-header`
Generate a `config.h` file with platform and capability detection:

```ucl
config-header {
    output = "config.h";
    platform = "auto";  # Define OS_LINUX, ARCH_X86_64, etc.
    
    check-headers = [
        "unistd.h",      # → HAVE_UNISTD_H
        "sys/stat.h",    # → HAVE_SYS_STAT_H
    ];
    
    check-functions = [
        "strlcpy",       # → HAVE_STRLCPY
        "getopt_long",   # → HAVE_GETOPT_LONG
    ];
    
    check-types = [
        "uint64_t",      # → HAVE_UINT64_T
        "socklen_t",     # → HAVE_SOCKLEN_T
    ];
    
    defines = [
        "VERSION=\"1.0.0\"",
        "ENABLE_LOGGING",
    ];
}
```

This generates a `config.h` file with appropriate `#define` statements based on what's available on the system.

---

## Platform Support

| Platform | Status | Compilers | Notes |
|----------|--------|-----------|-------|
| **GNU/Linux** | ✓ Tested | GCC, Clang | glibc 2.17+, musl rudimentary support |
| **IRIX 6.5** | ✓ Tested | MIPSpro, GCC | n32 ABI default, supports o32/n64 |
| **NetBSD** | ✓ Tested | GCC, Clang | 9.0+ |
| **FreeBSD** | ✓ Ready | Clang, GCC | 13.0+ |
| **Solaris/OpenIndiana** | ○ Planned | SunCC, GCC | Unsupported YET |

### Platform-Specific Notes

#### IRIX
- Default ABI is `n32` (new 32-bit)
- Specify ABI in project file: `build { abi = "n32"; }`
- MIPSpro uses different binaries for language standards:
  - C89: `/usr/bin/cc`
  - C99: `/usr/bin/c99`
  - C++: `/usr/bin/CC`
- Nekoware packages installed in `/usr/nekoware/lib32`

#### Linux
- Automatically detects distro-specific library paths
- Supports both `lib` and `lib64` layouts
- Debian/Ubuntu multiarch paths handled automatically

---

## Command Reference

### `kindler.lua bootstrap`

Bootstrap the system (run once per machine).

**Options:**
- `--force`, `-f` - Force re-bootstrap even if cache exists
- `--auto` - Non-interactive mode: trust the detected OS and use its preferred compiler

**Example:**
```bash
kindler.lua bootstrap --force
```

### `kindler.lua generate`

Generate build files from a `.kindler` project.

**Options:**
- `--file=<path>` - Specify project file (default: auto-detect)
- `--config=<name>` - Generate specific configuration (default: `release`)
- `--all-configs` - Generate all configurations
- `--target=<type>` - Override build system (`make`|`gmake`|`ninja`|`any`)
- `-D<option>=<value>` - Set a project option

**Examples:**
```bash
# Auto-detect project file, generate release config
kindler.lua generate

# Specific project file
kindler.lua generate --file=myproject.kindler

# Debug configuration
kindler.lua generate --config=debug

# All configurations
kindler.lua generate --all-configs

# Force Ninja output
kindler.lua generate --target=ninja
```

### `kindler.lua options`

List the options a project declares, with their defaults.

### `kindler.lua import`

Convert a basic Meson or CMake project to a `.kindler` file.

**Options:**
- `--from=<meson|cmake>` - Which build files to read (default: whichever is present)
- `--output=<path>` - File to write (default: `<project>.kindler` in the project directory)
- `--stdout` - Print the result instead
- `--force`, `-f` - Overwrite an existing file

```bash
kindler.lua import path/to/project
```

The project's build files are read, not run. Neither Meson nor CMake needs to be installed.

**Converted:** targets, sources, includes, defines, compiler and linker flags, links between targets, external dependencies, options, language standards, subdirectories, variables and simple `foreach` loops, and installation of programs, libraries and headers. `if` blocks that test the OS, architecture, compiler or an option become `when` blocks.

**Not converted:** configure-time checks and `configure_file` (see `config-header`), custom commands and generated sources, functions and macros, tests, library version suffixes, pkg-config and CMake package files. An `if` that depends on one of these is skipped.

Everything left out is listed with its file and line, on the terminal and at the top of the new file. Read that list before relying on the result. Optional dependencies are treated as present, and file globs are expanded once, at import.

### `kindler.lua info`

Show cached system information.

**Example:**
```bash
kindler.lua info
```

**Output:**
```
=== Kindler System Info ===

Cache: /home/user/.config/kindler/cache/hostname.lua
Generated: 2026-01-27 10:30:00

Operating System:
  Name: linux
  Version: 6.1.0
  Architecture: x86_64

Compilers:
  gcc 11.4.0 (default)
    Path: /usr/bin/gcc
  clang 14.0.0
    Path: /usr/bin/clang

Available Build Tools:
  * make
  * ninja
```

---

## Examples

### Simple Executable

```ucl
project {
    name = "hello";
    lang = "c99";
}

build {
    sources = ["hello.c"];
}
```

### Static Library with Dependencies

```ucl
project {
    name = "mylib";
    lang = "c11";
    version = "2.0.0";
    export-default = "make";
}

dependencies {
    requires = ["zlib >= 1.2.0"];
    prefer = "static";
}

build {
    sources = ["lib.c", "util.c", "parser.c"];
    output = "libmylib.a";
    type = "static";
    includes = ["include/"];
}

install {
    prefix = "/usr/local";
    includedir = "include";
}
```

### Cross-Platform Application

```ucl
project {
    name = "netapp";
    lang = "c99";
    version = "1.5.0";
    export-default = "any";
}

dependencies {
    requires = ["pthread", "mbedtls >= 2.16"];
    prefer = "any";
}

build {
    sources = [
        "main.c",
        "network.c",
        "protocol.c",
        "util.c"
    ];
    includes = ["include/", "src/"];
}

config {
    debug {
        cflags = ["-g", "-O0", "-Wall", "-Wextra"];
        defines = ["DEBUG", "VERBOSE_LOGGING"];
    };
    release {
        cflags = ["-O2", "-Wall"];
        defines = ["NDEBUG"];
        ldflags = ["-s"];
    };
    profile {
        cflags = ["-O2", "-pg"];
        ldflags = ["-pg"];
    };
}

config-header {
    output = "config.h";
    platform = "auto";
    check-headers = ["unistd.h", "sys/socket.h"];
    check-functions = ["strlcpy", "arc4random"];
    defines = ["VERSION=\"1.5.0\""];
}

install {
    prefix = "/usr/local";
    mandir = "share/man/man1";
}
```

---

## Installation

### From Source

```bash
git clone https://codeberg.org/SolusRaion/kindler.git
cd kindler
./kindler.lua bootstrap
```

### System-Wide Installation

```bash
# Copy to /usr/local
sudo mkdir -p /usr/local/share/kindler
sudo cp -r lib hints modules /usr/local/share/kindler/
sudo cp kindler.lua /usr/local/bin/kindler
sudo chmod +x /usr/local/bin/kindler

# Or install to ~/.local
mkdir -p ~/.local/share/kindler ~/.local/bin
cp -r lib hints modules ~/.local/share/kindler/
cp kindler.lua ~/.local/bin/kindler
chmod +x ~/.local/bin/kindler
```

Make sure `/usr/local/bin` or `~/.local/bin` is in your `PATH`.

---

## Troubleshooting

### "No valid cache found"

Run `kindler.lua bootstrap` to generate system cache.

### "pkgconf not found"

Install pkgconf:
- **Debian/Ubuntu**: `sudo apt install pkgconf`
- **FreeBSD/NetBSD**: `pkg install pkgconf` or `pkgin install pkgconf`
- **IRIX**: Available in nekoware

Kindler will work without pkgconf but dependency resolution will be limited to OS hints.

### "Compiler not found"

Make sure your compiler is installed and in `PATH`:
```bash
which gcc
which clang
which cc
```

Re-run bootstrap after installing compilers.

### Source files not found

Kindler looks for source files relative to the project file location. Ensure your `.kindler` file is in the correct directory.

---

## Philosophy & Design

### Why Declarative?

Turing-complete build systems (CMake, SCons) allow scripting, which leads to:
- Unmaintainable "build script soup"
- Platform-specific hacks scattered throughout
- Difficulty reasoning about builds

Kindler enforces separation: **describe your project, don't script your build.**

### Why Generate, Not Build?

Make and Ninja are battle-tested, optimized tools. Rather than reimplementing:
- Incremental builds
- Parallel execution
- Dependency tracking

Kindler generates correct build files and lets proven tools handle execution.

### Why Cached Bootstrap?

Detecting compilers and system capabilities is slow. By caching this once per system:
- Project generation is fast
- Multiple projects share system knowledge
- Reconfiguration is rare (only when toolchain changes)

### Why Non-Blocking?

Developers know their toolchains. Kindler provides information and warnings but never prevents builds. Want to compile C++20 with a C++98 compiler? Kindler will warn you, then let you try.

---

## Contributing

Contributions welcome! Areas of interest:

- Additional OS support (Solaris, AIX, HP-UX, etc.)
- Additional compiler hints (Intel ICC, PCC, TinyCC, etc.)
- Additional modules (test runners, packaging, etc.)
- Documentation improvements

Run the tests from the Kindler directory:

```bash
lua tests/test_conditions.lua
lua tests/test_import.lua
sh tests/test_build.sh
```

---

## License

MIT License - See [LICENSE](LICENSE) file for details.

---

## Links

- **Website**: [setsunasoftware.com/kindler](https://setsunasoftware.com/kindler/)
- **Repository**: [codeberg.org/SolusRaion/kindler](https://codeberg.org/SolusRaion/kindler)
- **Issues**: [codeberg.org/SolusRaion/kindler/issues](https://codeberg.org/SolusRaion/kindler/issues)

---

## Acknowledgments

Dr Shuppet of EPIC Linux for giving me the idea. 

The IRIX Network Community for continuing to support Setsuna Software and Kazuo Kuroi.

Kindler was developed to address the need for a simple, portable build system that works reliably across vintage UNIX systems (IRIX, Solaris) and modern platforms (GNU/Linux, BSD) without requiring complex configuration or abandoning declarative principles.
