require "sequel"
Sequel::Model.db = Sequel.sqlite(':memory:')
Sequel.extension :migration, :core_extensions
