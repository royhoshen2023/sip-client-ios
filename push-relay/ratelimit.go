package main

import (
	"sync"
	"time"
)

// maxBuckets bounds memory: past it, new keys are refused until idle buckets are swept.
const maxBuckets = 200_000

// limiter is a set of token buckets, one per key (a device token hash or a client IP).
type limiter struct {
	burst float64
	rate  float64 // tokens added per second
	now   func() time.Time

	mu      sync.Mutex
	buckets map[string]*bucket
}

type bucket struct {
	tokens float64
	last   time.Time
}

// newLimiter allows burst requests at once, then perMinute a minute. perMinute <= 0 disables it.
func newLimiter(burst int, perMinute float64) *limiter {
	return &limiter{
		burst:   float64(max(burst, 1)),
		rate:    perMinute / 60,
		now:     time.Now,
		buckets: map[string]*bucket{},
	}
}

func (l *limiter) allow(key string) bool {
	if l.rate <= 0 {
		return true
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.now()
	b := l.buckets[key]
	if b == nil {
		if len(l.buckets) >= maxBuckets {
			l.sweepLocked(now)
			if len(l.buckets) >= maxBuckets {
				return false
			}
		}
		b = &bucket{tokens: l.burst, last: now}
		l.buckets[key] = b
	}
	b.tokens = min(l.burst, b.tokens+now.Sub(b.last).Seconds()*l.rate)
	b.last = now
	if b.tokens < 1 {
		return false
	}
	b.tokens--
	return true
}

// sweep forgets buckets that have refilled completely: they behave like new ones.
func (l *limiter) sweep() {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.sweepLocked(l.now())
}

func (l *limiter) sweepLocked(now time.Time) {
	for key, b := range l.buckets {
		if b.tokens+now.Sub(b.last).Seconds()*l.rate >= l.burst {
			delete(l.buckets, key)
		}
	}
}

func (l *limiter) size() int {
	l.mu.Lock()
	defer l.mu.Unlock()
	return len(l.buckets)
}
