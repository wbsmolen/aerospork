// usage: lock: locks the session at once (SACLockScreenImmediate in login.framework). Only run-e2e.sh --lock runs it.
#include <dlfcn.h>
#include <stdio.h>
int main(void){void*h=dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login",RTLD_NOW);if(!h){puts(dlerror());return 1;}int(*f)(void)=dlsym(h,"SACLockScreenImmediate");if(!f){puts("no sym");return 1;}return f();}
