# frozen_string_literal: true
# Single source of truth: .ruby-version. A duplicated range here can drift from the version
# actually installed and used by CI and by build-docs.sh.
ruby file: '.ruby-version'

source "https://rubygems.org"
gem 'asciidoctor', '2.0.26'
gem 'pygments.rb', '5.0.0'
# asciidoctor requires these, and Ruby 4 no longer ships them as default gems.
gem 'logger', '1.7.0'
gem 'ostruct', '0.6.3'
