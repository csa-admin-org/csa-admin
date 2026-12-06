# frozen_string_literal: true

require "fileutils"

module TestHotCellServer
  module LazyRoot
    def root
      return super if defined?(@root) && !@root.nil?

      TestHotCellServer.ensure_started!
      super
    end
  end

  class << self
    attr_writer :worker

    def prepare_shared!
      @shared_root = File.join("/tmp", "hc-#{Process.pid}")
      @shared_owner_pid = Process.pid
      FileUtils.mkdir_p(@shared_root)
      register_exit_hook!
    end

    def ensure_started!
      if @shared_root
        ensure_shared_started!
        return
      end

      return if running?

      start(worker: @worker)
    end

    def reset_for_worker!(worker)
      @worker = worker
      @pid = nil
      @root = nil
      @owner_pid = nil
      HotCell.root = nil
    end

    def start(worker: nil)
      stop if running?

      suffix = worker ? "#{Process.pid}-w#{worker}" : Process.pid.to_s
      @root = File.join("/tmp", "hc-#{suffix}")
      @owner_pid = Process.pid
      @pid = spawn_server(@root)

      register_exit_hook!
      HotCell.root = @root
    end

    def stop
      stop_shared if @shared_owner_pid == Process.pid
      return unless @owner_pid == Process.pid

      if @pid
        terminate_pid(@pid, wait_child: true)
        @pid = nil
      end

      FileUtils.rm_rf(@root) if @root
      @root = nil
      @owner_pid = nil
    end

    private

    def ensure_shared_started!
      cell_dir = File.join(@shared_root, "active_storage")
      sockets = [ File.join(cell_dir, "work.sock"), File.join(cell_dir, "control.sock") ]
      if sockets.all? { |path| File.socket?(path) }
        HotCell.root = @shared_root
        return
      end

      lock_path = File.join(@shared_root, "start.lock")
      File.open(lock_path, File::RDWR | File::CREAT, 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        unless sockets.all? { |path| File.socket?(path) }
          pid = spawn_server(@shared_root, pgroup: true)
          File.write(File.join(@shared_root, "hotcell.pid"), pid.to_s)
        end
      end

      HotCell.root = @shared_root
    end

    def spawn_server(root, pgroup: false)
      cell_dir = File.join(root, "active_storage")
      FileUtils.mkdir_p(cell_dir)

      log_path = File.join(root, "hotcell.log")
      env = {
        "BUNDLE_GEMFILE" => Rails.root.join("hotcell/Gemfile").to_s,
        "HOTCELL_CONFIG" => Rails.root.join("hotcell/config.rb").to_s,
        "HOTCELL_OPERATIONS" => Rails.root.join("hotcell/operations").to_s,
        "HOTCELL_DIR" => cell_dir
      }

      spawn_options = { out: log_path, err: log_path }
      spawn_options[:pgroup] = true if pgroup

      pid = Bundler.with_unbundled_env do
        Process.spawn(env, "bundle", "exec", "hotcell", "--development", **spawn_options)
      end

      wait_for_sockets!(
        pid,
        log_path,
        File.join(cell_dir, "work.sock"),
        File.join(cell_dir, "control.sock"))
      pid
    end

    def stop_shared
      return unless @shared_root

      pid_path = File.join(@shared_root, "hotcell.pid")
      if File.exist?(pid_path)
        pid = File.read(pid_path).to_i
        terminate_pid(pid, wait_child: false) if pid.positive?
      end
      FileUtils.rm_rf(@shared_root)
      @shared_root = nil
      @shared_owner_pid = nil
    end

    def terminate_pid(pid, wait_child:)
      Process.kill("TERM", pid)
      if wait_child
        Process.wait(pid)
      else
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2
        while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
          Process.kill(0, pid)
          sleep 0.01
        end
      end
    rescue Errno::ESRCH, Errno::ECHILD
      nil
    end

    def running?
      @pid && @owner_pid == Process.pid && Process.waitpid(@pid, Process::WNOHANG).nil?
    rescue Errno::ECHILD
      false
    end

    def wait_for_sockets!(pid, log_path, *paths)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 15
      until paths.all? { |path| File.socket?(path) }
        if Process.waitpid(pid, Process::WNOHANG)
          log = File.exist?(log_path) ? File.read(log_path) : "(no log)"
          raise "Test Hot Cell exited before sockets were ready:\n#{log}"
        end
        if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
          terminate_pid(pid, wait_child: true)
          raise "Timed out waiting for Test Hot Cell sockets at #{paths.join(', ')}"
        end
        sleep 0.02
      end
    end

    def register_exit_hook!
      return if @exit_hook_registered

      @exit_hook_registered = true
      at_exit { TestHotCellServer.stop }
    end
  end
end

HotCell.singleton_class.prepend(TestHotCellServer::LazyRoot)

ActiveSupport::Testing::Parallelization.before_fork_hook do
  TestHotCellServer.prepare_shared!
end

ActiveSupport::Testing::Parallelization.run_cleanup_hook do
  TestHotCellServer.stop
end
