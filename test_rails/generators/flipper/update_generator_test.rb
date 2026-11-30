require "helper"
require "generators/flipper/active_record_generator"
require "generators/flipper/update_generator"

class UpdateGeneratorTest < Rails::Generators::TestCase
  tests Flipper::Generators::UpdateGenerator
  ROOT = File.expand_path("../../../../tmp/generators", __FILE__)
  destination ROOT
  setup :prepare_destination

  setup do
    ActiveRecord::Base.establish_connection(adapter: 'sqlite3', database: ':memory:')
  end

  teardown do
    ActiveRecord::Base.remove_connection
  end

  test "generates migrations" do
    run_generator

    assert_migration "db/migrate/create_flipper_tables.rb" do |migration|
      assert_method :up, migration do |up|
        assert_match(/create_table :flipper_features/, up)
        assert_match(/create_table :flipper_gates/, up)
      end

      assert_method :down, migration do |down|
        assert_match(/drop_table :flipper_features/, down)
        assert_match(/drop_table :flipper_gates/, down)
      end
    end

    assert_migration "db/migrate/change_flipper_gates_value_to_text.rb" do |migration|
      [:up, :down].each do |dir|
        assert_method :up, migration do |method|
          assert_match(/change_column/, method)
        end
      end
    end

    require_migrations

    silence { CreateFlipperTables.migrate(:up) }
    assert ActiveRecord::Base.connection.table_exists?(:flipper_features)
    assert ActiveRecord::Base.connection.table_exists?(:flipper_gates)

    assert ActiveRecord::Base.connection.column_exists?(:flipper_gates, :value, :string)
    silence { ChangeFlipperGatesValueToText.migrate(:up) }
    assert ActiveRecord::Base.connection.column_exists?(:flipper_gates, :value, :text)

    silence { ChangeFlipperGatesValueToText.migrate(:down) }
    assert ActiveRecord::Base.connection.column_exists?(:flipper_gates, :value, :string)

    silence { CreateFlipperTables.migrate(:down) }
    refute ActiveRecord::Base.connection.table_exists?(:flipper_features)
    refute ActiveRecord::Base.connection.table_exists?(:flipper_gates)
  end

  test "ChangeFlipperGatesValueToText is a noop if value is already text" do
    self.class.generator_class = Flipper::Generators::ActiveRecordGenerator
    run_generator

    self.class.generator_class = Flipper::Generators::UpdateGenerator
    run_generator

    assert_migration "db/migrate/create_flipper_tables.rb" do |migration|
      assert_method :up, migration do |up|
        assert_match(/text :value/, up)
      end
    end

    assert_migration "db/migrate/change_flipper_gates_value_to_text.rb"

    require_migrations

    silence { CreateFlipperTables.migrate(:up) }
    assert ActiveRecord::Base.connection.column_exists?(:flipper_gates, :value, :text)

    assert_nothing_raised do
      silence { ChangeFlipperGatesValueToText.migrate(:up) }
    end
    assert ActiveRecord::Base.connection.column_exists?(:flipper_gates, :value, :text)
  end

  test "generates migrations with a table prefix" do
    run_generator ["--table-prefix=cross_product_"]

    assert_migration "db/migrate/create_cross_product_flipper_tables.rb" do |migration|
      assert_match(/class CreateCrossProductFlipperTables/, migration)
      assert_match(/create_table :cross_product_flipper_features/, migration)
      assert_match(/create_table :cross_product_flipper_gates/, migration)
      assert_match(/name: :index_cross_product_flipper_gates_on_keys/, migration)
    end

    assert_migration "db/migrate/change_cross_product_flipper_gates_value_to_text.rb" do |migration|
      assert_match(/class ChangeCrossProductFlipperGatesValueToText/, migration)
      assert_match(/column_exists\? :cross_product_flipper_gates/, migration)
      assert_match(/indexes\(:cross_product_flipper_gates\)/, migration)
      assert_match(/remove_index :cross_product_flipper_gates, name: gate_index.name/, migration)
      assert_match(/change_column :cross_product_flipper_gates/, migration)
      assert_match(/name: :index_cross_product_flipper_gates_on_keys/, migration)
    end

    require_migrations

    silence { CreateCrossProductFlipperTables.migrate(:up) }
    assert ActiveRecord::Base.connection.table_exists?(:cross_product_flipper_features)
    assert ActiveRecord::Base.connection.table_exists?(:cross_product_flipper_gates)
    assert ActiveRecord::Base.connection.column_exists?(:cross_product_flipper_gates, :value, :string)

    silence { ChangeCrossProductFlipperGatesValueToText.migrate(:up) }
    assert ActiveRecord::Base.connection.column_exists?(:cross_product_flipper_gates, :value, :text)
  end

  test "generates runnable migrations with a table prefix without a trailing underscore" do
    run_generator ["--table-prefix=cross_app"]
    assert_migration "db/migrate/create_cross_appflipper_tables.rb", /class CreateCrossAppflipperTables /
    assert_migration "db/migrate/change_cross_appflipper_gates_value_to_text.rb", /class ChangeCrossAppflipperGatesValueToText /

    silence { run_migration_file(migration_file_name("db/migrate/create_cross_appflipper_tables.rb"), :up) }
    assert ActiveRecord::Base.connection.table_exists?(:cross_appflipper_features)
    assert ActiveRecord::Base.connection.column_exists?(:cross_appflipper_gates, :value, :string)

    silence { run_migration_file(migration_file_name("db/migrate/change_cross_appflipper_gates_value_to_text.rb"), :up) }
    assert ActiveRecord::Base.connection.column_exists?(:cross_appflipper_gates, :value, :text)
  ensure
    Object.send(:remove_const, :CreateCrossAppflipperTables) if defined?(::CreateCrossAppflipperTables)
    Object.send(:remove_const, :ChangeCrossAppflipperGatesValueToText) if defined?(::ChangeCrossAppflipperGatesValueToText)
  end

  test "runs migrations with a global table_name_prefix and table_name_suffix" do
    original_prefix = ActiveRecord::Base.table_name_prefix
    original_suffix = ActiveRecord::Base.table_name_suffix
    ActiveRecord::Base.table_name_prefix = "app_"
    ActiveRecord::Base.table_name_suffix = "_v1"

    run_generator
    require_migrations

    silence { CreateFlipperTables.migrate(:up) }
    assert ActiveRecord::Base.connection.column_exists?(:app_flipper_gates_v1, :value, :string)

    silence { ChangeFlipperGatesValueToText.migrate(:up) }
    assert ActiveRecord::Base.connection.column_exists?(:app_flipper_gates_v1, :value, :text)
    assert ActiveRecord::Base.connection.index_exists?(:app_flipper_gates_v1, [:feature_key, :key, :value], unique: true)

    assert_nothing_raised do
      silence { ChangeFlipperGatesValueToText.migrate(:up) }
    end
  ensure
    ActiveRecord::Base.table_name_prefix = original_prefix
    ActiveRecord::Base.table_name_suffix = original_suffix
  end

  test "rejects a table prefix that cannot name a migration" do
    ["CrossApp_", "cross-app_"].each do |prefix|
      error = assert_raises(Thor::Error) { run_generator ["--table-prefix=#{prefix}"], debug: true }
      assert_match(/lowercase letters, numbers and underscores/, error.message)
      assert_empty Dir.glob(File.join(destination_root, "db/migrate/*.rb"))
    end
  end

  def require_migrations
    # If these are not reloaded, then test order can cause failures
    Object.send(:remove_const, :CreateFlipperTables) if defined?(::CreateFlipperTables)
    Object.send(:remove_const, :ChangeFlipperGatesValueToText) if defined?(::ChangeFlipperGatesValueToText)
    Object.send(:remove_const, :CreateCrossProductFlipperTables) if defined?(::CreateCrossProductFlipperTables)
    Object.send(:remove_const, :ChangeCrossProductFlipperGatesValueToText) if defined?(::ChangeCrossProductFlipperGatesValueToText)

    Dir.glob("#{ROOT}/db/migrate/*.rb").each do |file|
      assert_nothing_raised do
        load file
      end
    end
  end
end
