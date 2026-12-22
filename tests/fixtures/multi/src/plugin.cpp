#include "multi.h"
#include <string>
static std::string name("plugin");
const char *plugin_name(void) { if (glue()) name += "+glue"; return name.c_str(); }
