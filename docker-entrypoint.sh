#!/bin/bash
sudo cron

# Report YJIT status at boot (informational; distinguishes built-in disabled vs missing).
if command -v ruby >/dev/null 2>&1; then
    ruby -e '
      status = if !RubyVM.const_defined?(:YJIT)
                 "not available"
               elsif RubyVM::YJIT.enabled?
                 "enabled"
               else
                 "disabled"
               end
      puts "YJIT: #{status}"
    ' 2>/dev/null || true
fi

exec "$@"
