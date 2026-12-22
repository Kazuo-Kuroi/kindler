#include "multi.h"
/* "class" is a C identifier: fails if this is compiled as C++ */
int glue(void) { int class = core_value() > 0; return class; }
