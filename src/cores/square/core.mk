#
# The core square: an enveloped square wave (included by ../../Makefile)
#

# By name only: for who writes a synth, as the one to begin from (the user, 1 January 2027)

OBJS += cores/square/tonegenerator.o
# (SQUARE_VOICES=3 in the environment: the most notes a TG plays, for tests/core-square.sh)
ifdef SQUARE_VOICES
DEFINE += -DSQUARE_VOICES=$(SQUARE_VOICES)
endif
