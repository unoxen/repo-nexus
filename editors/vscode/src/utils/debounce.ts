export interface DebouncedFunction<TArgs extends readonly unknown[]> {
  (...args: TArgs): void;
  cancel(): void;
  flush(): void;
}

export function createDebounced<TArgs extends readonly unknown[]>(
  fn: (...args: TArgs) => void,
  delayMs: number,
): DebouncedFunction<TArgs> {
  const safeDelay = Number.isFinite(delayMs) && delayMs >= 0 ? delayMs : 0;
  let timer: ReturnType<typeof setTimeout> | undefined;
  let pendingArgs: TArgs | undefined;

  const invoke = (): void => {
    const args = pendingArgs;
    pendingArgs = undefined;
    timer = undefined;
    if (args !== undefined) {
      fn(...args);
    }
  };

  const debounced = ((...args: TArgs): void => {
    pendingArgs = args;
    if (timer !== undefined) {
      clearTimeout(timer);
    }
    timer = setTimeout(invoke, safeDelay);
  }) as DebouncedFunction<TArgs>;

  debounced.cancel = (): void => {
    if (timer !== undefined) {
      clearTimeout(timer);
      timer = undefined;
    }
    pendingArgs = undefined;
  };

  debounced.flush = (): void => {
    if (timer !== undefined) {
      clearTimeout(timer);
      invoke();
    }
  };

  return debounced;
}
