#
# The core grain: clouds of short pieces of a sound (included by ../../Makefile)
#

OBJS += $(addprefix cores/grain/,tonegenerator.o clip.o coreapi.o)
