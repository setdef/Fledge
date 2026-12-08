/* A library that needs libweft by its own name, which no file of weave
 * has, as raylib-bindings' raygui needs libraylib. */
extern int weft_twice(int number);

int
warp_knot(int number)
{
    return weft_twice(number) + 1;
}
