import XCTest

final class ChoiceGroupsUITests: XCTestCase {
    @MainActor
    func testGroupedComboboxTouchSelectionAndFiltering() {
        let app = launchFixture()
        let trigger = app.buttons["Grouped Combobox"]
        trigger.tap()
        assertComboboxGroups(in: app)
        let restricted = app.buttons["Apricot"]
        XCTAssertFalse(restricted.isEnabled)
        restricted.tap()
        XCTAssertTrue(app.buttons["Apple"].exists)
        XCTAssertFalse(app.staticTexts["Combobox: Apricot"].exists)
        app.buttons["Carrot"].tap()
        assertChoice("Carrot", displayedAs: "Combobox", trigger: trigger, in: app)

        trigger.tap()
        assertComboboxGroups(in: app)
        let search = searchField(in: app)
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Cel")
        let celery = app.buttons["Celery"]
        XCTAssertTrue(app.staticTexts["Fruit"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(celery.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Vegetables"].exists)
        for label in ["Apple", "Apricot", "Carrot"] {
            XCTAssertFalse(app.buttons[label].exists)
        }
        celery.tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))
        assertChoice("Celery", displayedAs: "Combobox", trigger: trigger, in: app)
    }

    @MainActor
    func testGroupedComboboxKeysSkipDisabledAndEscapePreservesSelection() {
        let app = launchFixture()
        let trigger = app.buttons["Grouped Combobox"]
        trigger.tap()
        assertComboboxGroups(in: app)
        let search = searchField(in: app)
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeKey(.downArrow, modifierFlags: [])
        search.typeKey(.downArrow, modifierFlags: [])
        search.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))
        assertChoice("Carrot", displayedAs: "Combobox", trigger: trigger, in: app)

        trigger.tap()
        assertComboboxGroups(in: app)
        let reopenedSearch = searchField(in: app)
        XCTAssertTrue(reopenedSearch.waitForExistence(timeout: 5))
        reopenedSearch.tap()
        reopenedSearch.typeKey(.upArrow, modifierFlags: [])
        reopenedSearch.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(reopenedSearch.waitForNonExistence(timeout: 5))
        assertChoice("Carrot", displayedAs: "Combobox", trigger: trigger, in: app)
    }

    @MainActor
    func testGroupedMultiSelectEmptySearchAndRemoval() {
        let app = launchFixture()
        let trigger = app.buttons["Grouped multi-select"]
        trigger.tap()
        assertComboboxGroups(in: app)
        let done = app.buttons["Done"]
        XCTAssertTrue(done.exists)
        app.buttons["Apple"].tap()
        app.buttons["Carrot"].tap()
        let search = searchField(in: app)
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("ZZZZ")
        XCTAssertTrue(app.staticTexts["No results"].waitForExistence(timeout: 5))
        for title in ["Fruit", "Vegetables", "Empty group"] {
            XCTAssertFalse(app.staticTexts[title].exists)
        }
        done.tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))
        let apple = app.buttons["Remove Apple"]
        let carrot = app.buttons["Remove Carrot"]
        XCTAssertTrue(apple.waitForExistence(timeout: 5))
        XCTAssertTrue(carrot.exists)
        XCTAssertEqual(trigger.value as? String, "Apple, Carrot")
        apple.tap()
        XCTAssertTrue(apple.waitForNonExistence(timeout: 5))
        XCTAssertTrue(carrot.exists)
        XCTAssertEqual(trigger.value as? String, "Carrot")
    }

    @MainActor
    func testGroupedNativeSelectDisablesApricotAndSelectsCarrot() {
        let app = launchFixture()
        let trigger = element("Grouped Select", in: app)
        trigger.tap()
        let apple = element("Apple", in: app)
        XCTAssertTrue(apple.waitForExistence(timeout: 5))
        XCTAssertTrue(element("Fruit", in: app).exists)
        XCTAssertTrue(element("Vegetables", in: app).exists)
        XCTAssertFalse(element("Empty group", in: app).exists)
        let restricted = element("Apricot", in: app)
        XCTAssertTrue(restricted.exists)
        XCTAssertFalse(restricted.isEnabled)
        restricted.tap()
        XCTAssertTrue(apple.exists)
        XCTAssertFalse(app.staticTexts["Select: Apricot"].exists)
        element("Carrot", in: app).tap()
        XCTAssertTrue(apple.waitForNonExistence(timeout: 5))
        assertChoice("Carrot", displayedAs: "Select", trigger: trigger, in: app)
    }

    @MainActor
    private func assertComboboxGroups(in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Fruit"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Vegetables"].exists)
        for choice in ["Apple", "Apricot", "Carrot"] {
            XCTAssertTrue(app.buttons[choice].exists)
        }
        XCTAssertFalse(app.staticTexts["Empty group"].exists)
    }

    @MainActor
    private func assertChoice(_ value: String, displayedAs control: String, trigger: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["\(control): \(value)"].waitForExistence(timeout: 5))
        XCTAssertEqual(trigger.value as? String, value)
    }

    @MainActor
    private func searchField(in app: XCUIApplication) -> XCUIElement {
        app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "Search")).firstMatch
    }

    @MainActor
    private func element(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    @MainActor
    private func launchFixture() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--choice-groups-interaction", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["Grouped Combobox"].waitForExistence(timeout: 10))
        return app
    }
}
