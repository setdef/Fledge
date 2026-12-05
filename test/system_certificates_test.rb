# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# The certificate edits the Ruby of the macOS and glibc Linux runtimes
# takes, as jdx/ruby's Ruby has them: the computer's own certificates
# first, and the bundle beside the Ruby only where it has none.
class SystemCertificatesTest < Minitest::Test
  # crypto/x509/x509_def.c's two functions, as OpenSSL's release writes them.
  X509_DEF = <<~C
    #include <stdio.h>
    #include "internal/e_os.h"
    #include "internal/cryptlib.h"

    const char *X509_get_default_cert_dir(void)
    {
    #if defined(_WIN32)
        RUN_ONCE(&openssldir_setup_init, do_openssldir_setup);
        return x509_cert_dirptr;
    #else
        return X509_CERT_DIR;
    #endif
    }

    const char *X509_get_default_cert_file(void)
    {
    #if defined(_WIN32)
        RUN_ONCE(&openssldir_setup_init, do_openssldir_setup);
        return x509_cert_fileptr;
    #else
        return X509_CERT_FILE;
    #endif
    }
  C

  # OpenSSL's default file and folder are the first of the computer's it
  # can read, or the one JDX_RUBY_SSL_CERT_FILE or JDX_RUBY_SSL_CERT_DIR
  # names, and its own built-in ones only where there is none; an
  # OpenSSL whose functions read otherwise stops the build.
  def test_openssls_default_certificates_are_the_computers_own
    Dir.mktmpdir do |source|
      path = File.join(source, "crypto", "x509", "x509_def.c")
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, X509_DEF)

      RuntimeBuilder::SystemCertificates.edit_openssl(source)

      text = File.read(path)
      assert_includes text, "#include <unistd.h>\n"
      assert_includes text, %(ossl_safe_getenv("JDX_RUBY_SSL_CERT_FILE"))
      assert_includes text, %(ossl_safe_getenv("JDX_RUBY_SSL_CERT_DIR"))
      assert_includes text, "jdx_cert_file[0] != '\\0'"
      assert_includes text, %(        "/etc/ssl/certs/ca-certificates.crt",\n        "/etc/pki/tls/certs/ca-bundle.crt",\n)
      assert_includes text, %(        "/etc/ssl/certs",\n        "/etc/pki/tls/certs",\n        NULL\n)
      assert_equal 2, text.scan("#if defined(_WIN32)").size
      assert_raises(RuntimeError) { RuntimeBuilder::SystemCertificates.edit_openssl(source) }
    end
  end

  # openssl.rb names the bundle beside the Ruby in SSL_CERT_FILE only
  # where the computer has none of its own bundle files, and leaves ENV
  # alone where SSL_CERT_FILE or SSL_CERT_DIR is set; it copies
  # JDX_RUBY_SSL_CERT_FILE into SSL_CERT_FILE when that file exists.
  def test_openssl_rb_falls_back_on_the_bundle_only_where_the_computer_has_none
    Dir.mktmpdir do |dir|
      ruby = File.join(dir, "root", "lib", "ruby")
      FileUtils.mkdir_p(File.join(ruby, "4.1.0"))
      File.write(File.join(ruby, "4.1.0", "openssl.rb"), "# frozen_string_literal: true\nrequire 'openssl.so'\n")
      FileUtils.mkdir_p(File.join(dir, "root", "libexec"))
      bundle = File.join(dir, "root", "libexec", "cert.pem")
      File.write(bundle, "")

      RuntimeBuilder::SystemCertificates.edit_ruby(ruby)

      edited = File.read(File.join(ruby, "4.1.0", "openssl.rb")).delete_suffix("require 'openssl.so'\n")
      cases = [
        {},
        { "SSL_CERT_FILE" => "/elsewhere.pem" },
        { "SSL_CERT_DIR" => dir },
        { "JDX_RUBY_SSL_CERT_FILE" => bundle },
      ]
      script = File.join(dir, "set.rb")
      File.write(script, <<~RUBY)
        RbConfig.singleton_class.define_method(:ruby) { #{File.join(dir, 'root', 'bin', 'ruby').dump} }
        print(#{cases.inspect}.map do |env|
          %w[SSL_CERT_FILE SSL_CERT_DIR JDX_RUBY_SSL_CERT_FILE JDX_RUBY_SSL_CERT_DIR].each { |name| ENV.delete(name) }
          ENV.update(env)
          eval(#{edited.dump})
          ENV["SSL_CERT_FILE"]
        end.inspect)
      RUBY
      own = RuntimeBuilder::SystemCertificates::FILES.any? { |file| File.exist?(file) }

      assert_equal [own ? nil : bundle, "/elsewhere.pem", nil, bundle].inspect, IO.popen([RbConfig.ruby, script], &:read)
    end
  end
end
