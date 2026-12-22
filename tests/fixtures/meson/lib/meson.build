srcs = ['add.c', 'mul.c']
core_args = []
public_args = []
if get_option('trace').enabled()
  srcs += 'trace.c'
  public_args += '-DCALC_TRACE=1'
endif
if get_option('round') == 'down'
  core_args += ['-DROUND_DOWN']
endif
core = static_library('calc_core', srcs, include_directories: inc,
                      dependencies: m_dep, c_args: core_args + public_args)
core_dep = declare_dependency(link_with: core, include_directories: inc,
                              compile_args: public_args)
