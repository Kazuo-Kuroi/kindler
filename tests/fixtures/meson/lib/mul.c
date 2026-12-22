#include "calc/calc.h"
#include <math.h>
double calc_mul(double a, double b) {
#ifdef ROUND_DOWN
    return floor(a * b);
#else
    return round(a * b);
#endif
}
