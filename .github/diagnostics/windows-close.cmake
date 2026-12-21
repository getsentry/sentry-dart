# Keep Release optimizations. Make the native stacks readable on the runner.
target_compile_options(sentry PRIVATE /Zi /FS)
target_compile_options(breakpad_client PRIVATE /Zi /FS)
target_link_options(sentry PRIVATE /DEBUG:FULL /INCREMENTAL:NO /OPT:REF /OPT:ICF)

# Remember the ID CreateThread returned. Do this at startup, so we don't
# introduce an extra system call immediately before TerminateThread.
get_target_property(external breakpad_client SOURCE_DIR)
set(handler "${external}/breakpad/src/client/windows/handler/exception_handler.cc")
file(READ "${handler}" code)
if(NOT code MATCHES "diagnostic_handler_tid")
  string(REPLACE "assert(handler_thread_ != nullptr);"
    "diagnostic_handler_tid = thread_id; assert(handler_thread_ != nullptr);"
    updated "${code}")
  if(updated STREQUAL code)
    message(FATAL_ERROR "Could not locate the Breakpad handler thread creation")
  endif()
  file(WRITE "${handler}"
    "extern \"C\" { __declspec(dllexport) volatile unsigned long diagnostic_handler_tid = 0; }\n"
    "${updated}")
endif()
