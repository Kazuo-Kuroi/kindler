#include "calc/calc.h"
double calc_add(double a, double b) {
#ifdef CALC_TRACE
    calc_trace("add");
#endif
    return a + b;
}
