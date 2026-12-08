#include "tally.h"

long
tally_sum(const long *values, size_t count)
{
    long sum = 0;
    for (size_t i = 0; i < count; i++) {
        sum += values[i];
    }
    return sum;
}
