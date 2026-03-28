#ifndef __GENERIC_PRESCALE_H
#define __GENERIC_PRESCALE_H
// Logical clock frequency after applying CLOCK_PRESCALE_SHIFT.
// All timer logic operates in logical ticks; only the hardware timer
// read/write functions translate between logical and physical ticks.

#include "autoconf.h" // CONFIG_CLOCK_FREQ, CONFIG_CLOCK_PRESCALE_SHIFT

#define LOGICAL_CLOCK_FREQ (CONFIG_CLOCK_FREQ >> CONFIG_CLOCK_PRESCALE_SHIFT)

#endif // prescale.h
