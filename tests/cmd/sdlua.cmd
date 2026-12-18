wait 1500
lua print('src', debug.getinfo(require'midi'.start, 'S').source, debug.getinfo(require'main'.start, 'S').source)
lua print('safe', MINIDEXED_SAFE and 1 or 0)
quit 0
