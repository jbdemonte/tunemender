#ifndef TUNEMENDER_CATOMICS_H
#define TUNEMENDER_CATOMICS_H

// Two threads, one writer of each value: the value is published with release and read with acquire,
// so that what was written before it (the samples of a ring) is seen by the thread that reads it.
// Neither ever waits: safe on a sound thread.

static inline long tm_load_acquire(const long *place) { return __atomic_load_n(place, __ATOMIC_ACQUIRE); }
static inline void tm_store_release(long *place, long value) { __atomic_store_n(place, value, __ATOMIC_RELEASE); }

#endif
