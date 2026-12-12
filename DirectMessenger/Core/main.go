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
	generation int64
	requests chan []byte
}

var sessionMu sync.Mutex
var transitionMu sync.Mutex
var session *mobileSession
var activeCore *libhermes.Core

//export MMStart
func MMStart(dataDir, proxyURL *C.char, generation C.longlong, resumeSession C.int, callback C.mm_callback) {
	dir, proxy := C.GoString(dataDir), C.GoString(proxyURL)
	next := &mobileSession{generation: int64(generation), requests: make(chan []byte, 4096)}

	sessionMu.Lock()
	if session != nil {
		close(session.requests)
	}
	session = next
	sessionMu.Unlock()

	go func() {
		transitionMu.Lock()
		defer transitionMu.Unlock()
		sessionMu.Lock()
		current := session == next
		sessionMu.Unlock()
		if !current {
			return
		}

		if activeCore != nil {
			activeCore.StopMobile()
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
		activeCore = core
		ready := make(chan struct{})
		go func() {
			<-ready
			for data := range next.requests {
				sessionMu.Lock()
				current := session == next
				sessionMu.Unlock()
				if !current {
					return
				}
				core.HandleRequest(data)
			}
		}()
		core.Start(ready, resumeSession != 0)
	}()
}

//export MMRequest
func MMRequest(generation C.longlong, request *C.char) C.int {
	sessionMu.Lock()
	defer sessionMu.Unlock()
	if session == nil || session.generation != int64(generation) {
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
