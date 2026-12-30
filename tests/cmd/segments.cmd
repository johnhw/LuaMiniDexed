# Read the simulated HT16K33s through the native bus, with a pointer write.
wait 1200
lua local i=require("i2c") local r=assert(i.write_read(0x70,{0},10)) print("seg-auto "..table.concat(r,",")) print("seg-absent "..tostring(i.write(0x77,{0})))
lua local s=require("segments") assert(s.take(1)):text("12.34"):colon(true) assert(s.take(2)):text("ABCD1234")
wait 300
lua for a=0x70,0x72 do local r=assert(require("i2c").write_read(a,{0},10)) print("seg-ram "..a.." "..table.concat(r,",")) end
lua assert(require("segments").take(2)):text("X.  X")
wait 200
lua local s=require("segments") assert(s.release(1)) assert(s.release(2))
wait 250
lua print("seg-back "..table.concat(assert(require("i2c").write_read(0x70,{0},10)),","))
quit 0
