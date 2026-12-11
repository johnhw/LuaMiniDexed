wait 1500
lua print('src', debug.getinfo(require'midi'.start, 'S').source, debug.getinfo(require'main'.start, 'S').source)
lua print('safe', require'native'.md_safe_mode())
quit 0
