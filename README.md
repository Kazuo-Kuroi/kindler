# Kindler Build System

**Status:** Early Development (v0.1.0)

A declarative, cached, bootstrapped build system for UNIX-like platforms.

Kindler generates Makefiles and Ninja files from simple project descriptions,
leveraging platform-specific knowledge to produce correct builds across
IRIX, Linux, BSD, and Solaris systems.

## Features

- **Declarative:** UCL-based project files, no scripting
- **Portable:** Runs on IRIX 6.5, Linux, NetBSD, FreeBSD, Solaris
- **Cached:** One-time bootstrap per system
- **Generator-based:** Outputs to Make/Ninja, doesn't reinvent the wheel
- **Non-blocking:** Warns but never prevents experimental builds

## Requirements

- Lua 5.1+ (5.1, 5.2, 5.3, or 5.4)
- POSIX shell and utilities
- Make or Ninja (for building)
- pkgconf 0.9.6 and up (pkg-config not supported)

## Quick Start

# Bootstrap (one-time per system)
$ ./kindler.lua bootstrap

# Create a project
$ cat > project.ucl <<EOF
project {
    name = "hello";
    lang = "c99";
    export-default = "make";
}
build {
    sources = ["hello.c"];
    output = "hello";
    type = "executable";
}
EOF

# Generate build files
$ ./kindler.lua generate

# Build
$ make
```

## Documentation

See [SPECIFICATION.md](SPECIFICATION.md) for the complete design.
