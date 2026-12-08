/* A library for Ruby to open through Fiddle: it calls nothing of Ruby's
 * and defines no Init function. */

/* The temperature, in degrees Celsius, at which a glaze of +cone+
 * matures, for the cones from 04 (as -4) to 10. */
int
glaze_celsius(int cone)
{
    return 1063 + 20 * (cone + 4);
}
