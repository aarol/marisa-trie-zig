# Check that everything works
check: build-example
    zig build
    zig build check
    zig build bench-build
    zig build test

[working-directory: 'example']
build-example:
    zig build run
