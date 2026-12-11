module Flipper
  class Expression
    # Extended by functions that cast a value, like Time. A cast returns nil
    # for a value it can't read, and Expression#evaluate fails every comparison
    # with it instead of comparing nil.
    module Cast
    end
  end
end
