require "test_helper"

# Issue #244: "updating a post does not save".
#
# The controller test sends a PATCH written by hand, so it says nothing about
# the form a person actually submits. These tests read the edit page with an
# HTML5 parser, which builds the same tree a browser builds, and then send
# exactly what that form contains.
class PostEditFormTest < ActionDispatch::IntegrationTest
  setup do
    @post = posts(:one)
    sign_in_as(users(:one))
  end

  test "submitting the edit form of a post without a cover image stores the new values" do
    page = edit_page

    submit post_form(page), with: { "post[title]" => "Edited without a cover", "post[body]" => "<p>New body one</p>" }, uncheck: "post[public]"

    assert_redirected_to post_url(@post)
    @post.reload
    assert_equal "Edited without a cover", @post.title
    assert_equal "New body one", @post.body.to_plain_text
    assert_not @post.public?
  end

  # Every post gets a cover image a moment after it is created (the background
  # job attaches one), so this is the form people edit in practice.
  test "submitting the edit form of a post with a cover image stores the new values and keeps the cover" do
    attach_cover
    page = edit_page

    submit post_form(page), with: { "post[title]" => "Edited with a cover", "post[body]" => "<p>New body two</p>" }, uncheck: "post[public]"

    assert_redirected_to post_url(@post)
    @post.reload
    assert_equal "Edited with a cover", @post.title
    assert_equal "New body two", @post.body.to_plain_text
    assert_not @post.public?
    assert @post.cover_image.attached?, "an empty file field must not remove the cover image"
  end

  # HTML has no form inside a form: the parser drops the inner <form> tag, and
  # the inner </form> then closes the outer form early. Whatever follows is
  # left outside any form.
  test "no page of the post form puts a form inside a form" do
    assert_no_dropped_form_tags new_post_url
    assert_no_dropped_form_tags edit_post_url(@post)
    attach_cover
    assert_no_dropped_form_tags edit_post_url(@post)
  end

  test "every field of the edit form belongs to the form, also when the post has a cover image" do
    attach_cover
    form = post_form(edit_page)

    names = controls_of(form).map { |control| control["name"] }
    %w[post[title] post[body] post[cover_image] post[public] commit].each do |name|
      assert_includes names, name, "#{name} is outside the post form, so the browser does not send it"
    end
    assert_equal [ "patch" ], controls_of(form).select { |c| c["name"] == "_method" }.map { |c| c["value"] },
                 "the post form must carry one _method, patch"
  end

  # Enter in the title field presses the first submit button of the form.
  test "the default button of the edit form is Update, also when the post has a cover image" do
    attach_cover
    form = post_form(edit_page)

    default_button = controls_of(form).find { |control| submit_button?(control) }

    assert_not_nil default_button, "the post form has no submit button"
    assert_equal "commit", default_button["name"]
    assert_equal "Update Post", default_button["value"]
  end

  test "the delete-cover button on the edit page deletes the cover image, not the post" do
    attach_cover
    page = edit_page
    button = page.css("button").find { |b| b.text.include?("Delete & Regenerate Cover") }
    assert_not_nil button, "the edit page of a post with a cover shows the delete-cover button"

    assert_no_difference("Post.count") do
      submit owner_form(button), submitter: button
    end

    assert_redirected_to post_url(@post)
    assert_equal "Cover image deleted. Regenerating new cover...", flash[:notice]
    assert_not @post.reload.cover_image.attached?
  end

  private

  def attach_cover
    @post.cover_image.attach(io: StringIO.new("fake-image-bytes"), filename: "cover.png", content_type: "image/png")
  end

  def edit_page
    get edit_post_url(@post)
    assert_response :success
    Nokogiri::HTML5(response.body)
  end

  def post_form(page)
    page.at_css("form[action='#{post_path(@post)}']") || flunk("no form posts to #{post_path(@post)}")
  end

  def assert_no_dropped_form_tags(url)
    get url
    assert_response :success
    written = response.body.scan(/<form\b/).size
    parsed  = Nokogiri::HTML5(response.body).css("form").size
    assert_equal written, parsed, "#{url}: the template writes #{written} <form> tags but the browser keeps #{parsed}: one form sits inside another"
  end

  # The form a control is submitted with: the one named by its form attribute,
  # or else the nearest form around it.
  def owner_form(control)
    return control.document.at_css("form##{control['form']}") if control["form"]

    control.ancestors("form").first
  end

  def controls_of(form)
    form.document.css("input, textarea, select, button").select { |control| owner_form(control) == form }
  end

  def submit_button?(control)
    (control.name == "input" && %w[submit image].include?(control["type"])) ||
      (control.name == "button" && [ nil, "submit" ].include?(control["type"]))
  end

  # Sends what a browser sends for this form: the fields the form owns, in
  # order, with the pressed button; unchecked boxes and other buttons left
  # out; a file field with no file chosen sent as an empty file part.
  def submit(form, with: {}, uncheck: nil, submitter: nil)
    submitter ||= controls_of(form).find { |control| control["name"] == "commit" && submit_button?(control) }
    assert_not_nil submitter, "the Update button is not part of the post form: pressing it sends nothing"

    parts = controls_of(form).filter_map do |control|
      name = control["name"]
      next if name.nil? || control["disabled"]
      next if submit_button?(control) && control != submitter
      next if control["type"] == "checkbox" && (control["checked"].nil? || name == uncheck)
      next [ name, :empty_file ] if control["type"] == "file"

      [ name, with.fetch(name, control["value"].to_s) ]
    end
    assert_empty with.keys - parts.map(&:first), "the form does not own these fields"

    boundary = "----PostEditFormTest"
    body = parts.map do |name, value|
      if value == :empty_file
        "--#{boundary}\r\nContent-Disposition: form-data; name=\"#{name}\"; filename=\"\"\r\nContent-Type: application/octet-stream\r\n\r\n\r\n"
      else
        "--#{boundary}\r\nContent-Disposition: form-data; name=\"#{name}\"\r\n\r\n#{value}\r\n"
      end
    end.join + "--#{boundary}--\r\n"

    post form["action"], params: body, headers: { "Content-Type" => "multipart/form-data; boundary=#{boundary}" }
  end
end
