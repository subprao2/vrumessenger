// Package main adapts LibHermes's JSON API to the Swift application's C ABI.
package main

/*
#include <stdlib.h>
typedef void (*mm_callback)(long long generation, const char *message);
static inline void mm_invoke(mm_callback cb, long long generation, const char *message) { cb(generation, message); }
*/
import "C"

import (
	"hermes/libhermes"
	"sync"
	"unsafe"
)

type mobileSession struct {
	requests chan []byte
}

var sessionMu sync.Mutex
var sessions = make(map[int64]*mobileSession)
var pathLocks sync.Map

//export MMStart
func MMStart(dataDir, proxyURL *C.char, generation C.longlong, resumeSession C.int, callback C.mm_callback) {
	dir, proxy := C.GoString(dataDir), C.GoString(proxyURL)
	key := int64(generation)
	next := &mobileSession{requests: make(chan []byte, 4096)}
	sessionMu.Lock()
	sessions[key] = next
	sessionMu.Unlock()

	go func() {
		lock, _ := pathLocks.LoadOrStore(dir, &sync.Mutex{})
		mu := lock.(*sync.Mutex)
		mu.Lock()
		defer mu.Unlock()
		sessionMu.Lock()
		current := sessions[key] == next
		sessionMu.Unlock()
		if !current {
			return
		}
		core := libhermes.NewCore(dir, func(data []byte) {
			if callback == nil {
				return
			}
			message := C.CString(string(data))
			C.mm_invoke(callback, generation, message)
			C.free(unsafe.Pointer(message))
		})
		core.ConfigureMobileProxy(proxy)
		defer core.StopMobile()
		ready := make(chan struct{})
		core.Start(ready, resumeSession != 0)
		for data := range next.requests {
			sessionMu.Lock()
			current := sessions[key] == next
			sessionMu.Unlock()
			if !current {
				return
			}
			core.HandleRequest(data)
		}
	}()
}

//export MMStop
func MMStop(generation C.longlong) {
	sessionMu.Lock()
	defer sessionMu.Unlock()
	key := int64(generation)
	if current := sessions[key]; current != nil {
		delete(sessions, key)
		close(current.requests)
	}
}

//export MMRequest
func MMRequest(generation C.longlong, request *C.char) C.int {
	sessionMu.Lock()
	defer sessionMu.Unlock()
	session := sessions[int64(generation)]
	if session == nil {
		return 0
	}
	select {
	case session.requests <- []byte(C.GoString(request)):
		return 1
	default:
		return 0
	}
}

func main() {}
