#ifndef CALC_H
#define CALC_H
#ifdef __cplusplus
extern "C" {
#endif
double calc_add(double, double);
double calc_mul(double, double);
const char *calc_platform(void);
void calc_trace(const char *);
#ifdef __cplusplus
}
#endif
#endif
