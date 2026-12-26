# frozen_string_literal: true

# A stand-in for the two programs that seal a Mac app's bundle, at the
# seams Fledge::MacBundle::Codesign and Fledge::Rcodesign cross, so that a
# build of a windowed Mac app runs on a computer that has neither.
module StandInSeal
  def self.with
    codesign = Fledge::MacBundle::Codesign.method(:call)
    fetch = Fledge::Rcodesign.method(:fetch)
    seal = -> (_bundle, unwritten: {}) {}
    Fledge::MacBundle::Codesign.define_singleton_method(:call, seal)
    Fledge::Rcodesign.define_singleton_method(:fetch) { |*, **| seal }
    yield
  ensure
    Fledge::MacBundle::Codesign.define_singleton_method(:call, codesign)
    Fledge::Rcodesign.define_singleton_method(:fetch, fetch)
  end
end
