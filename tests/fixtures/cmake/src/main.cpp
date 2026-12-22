#include "calc/calc.h"
#include <cstdio>
#include <memory>
int main() {
    auto x = std::make_unique<double>(calc_add(1, 2));   // needs C++14
    std::printf("%s %s %g %g %s\n", BANNER, VERSION, *x, calc_mul(1.7, 1), calc_platform());
}
