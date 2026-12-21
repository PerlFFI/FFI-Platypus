/* calls a function that does not exist (gh#400) */
extern int ffi_probe_runner_missing_function(void);

int
dlmain(int argc, char *argv[])
{
  (void)argc;
  (void)argv;
  return ffi_probe_runner_missing_function() == 42 ? 0 : 2;
}
