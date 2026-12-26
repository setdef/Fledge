# frozen_string_literal: true

# A bound on the objects a block allocates, for a reader that must refuse a
# file at once rather than do the work the file asks for. Work shows as
# allocations, and a busy computer changes how long they take, not how
# many there are.
module AllocationBound
  def assert_allocates_at_most(objects, message = nil)
    before = GC.stat(:total_allocated_objects)
    yield
    assert_operator GC.stat(:total_allocated_objects) - before, :<=, objects, message
  end
end
