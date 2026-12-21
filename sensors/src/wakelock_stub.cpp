// Container has no suspend; wake locks are no-ops.
extern "C" int acquire_wake_lock(int, const char*) { return 0; }
extern "C" int release_wake_lock(const char*) { return 0; }
