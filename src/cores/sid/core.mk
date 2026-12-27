#
# The core sid: the C64's sound chip, by reSID (included by ../../Makefile)
#

$(call upstream,sid)
OBJS += cores/sid/tonegenerator.o cores/sid/coreapi.o
OBJS += $(addprefix cores/sid/upstream/src/,sid.o voice.o wave.o envelope.o filter.o extfilt.o pot.o \
	$(foreach w,_ST P_T PS_ PST,wave6581_$(w).o wave8580_$(w).o))
