/* The library libwarp needs, which names itself libweft.so.1 (its SONAME)
 * or @rpath/libweft.1.dylib (its install name), though weave carries it
 * as libweft.ARCH.so or libweft.ARCH.dylib, as raylib-bindings carries
 * libraylib. */
int
weft_twice(int number)
{
    return number * 2;
}
