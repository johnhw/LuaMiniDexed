#
# The core epiano: an electric piano, by a physical model of its tines (included by ../../Makefile)
#

OBJS += $(addprefix cores/epiano/,tonegenerator.o engine/epiano.o)
