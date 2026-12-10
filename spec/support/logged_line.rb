# The one line the block logs. Any other number of lines fails the example.
module LoggedLine
  def logged_line
    lines = []
    allow(AppLogger.instance).to receive(:info) { |message| lines << message }
    yield
    lines => [line]
    line
  end
end

RSpec.configure { |config| config.include LoggedLine }
