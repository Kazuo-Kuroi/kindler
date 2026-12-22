project('calc', 'c', 'cpp', version: '2.1.0',
        default_options: ['c_std=gnu11', 'cpp_std=gnu++14', 'warning_level=1'])

cc = meson.get_compiler('c')
inc = include_directories('include')
m_dep = cc.find_library('m', required: false)
threads = dependency('threads')
add_project_arguments('-Wshadow', language: 'c')

system = host_machine.system()
if system == 'linux'
  platform_src = files('src/plat_linux.c')
elif system in ['freebsd', 'netbsd']
  platform_src = files('src/plat_bsd.c')
else
  platform_src = files('src/plat_other.c')
endif

subdir('lib')

if get_option('tools')
  args = ['-DBANNER="@0@"'.format(get_option('banner'))]
  args += '-DVERSION="' + meson.project_version() + '"'
  executable('calc', 'src/main.cpp', platform_src,
             dependencies: [core_dep, threads],
             c_args: args, cpp_args: args,
             install: true)
endif

install_headers('include/calc/calc.h', subdir: 'calc')
