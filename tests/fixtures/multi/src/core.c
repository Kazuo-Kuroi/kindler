#include "multi.h"
#include "core.h"
#include <math.h>
#include <stdio.h>
double core_value(void) { volatile double x = BACKEND * 8.0; return sqrt(x * x); }
const char *core_info(void) { return PLATFORM " " VERSION " " GREETING; }
