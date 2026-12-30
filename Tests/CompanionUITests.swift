import XCTest

final class CompanionUITests:XCTestCase {
    @MainActor func testProDashboardSyntheticPreview() {
        let app=XCUIApplication()
        app.launchEnvironment["IKAWA_UI_TEST_ARCHIVE"]=UUID().uuidString
        app.launchEnvironment["IKAWA_UI_TEST_DASHBOARD"]="1"
        app.launch()
        app.buttons["Bluetooth Diagnostics"].tap()
        app.buttons["temperatureUnit-F"].tap()
        app.buttons["Close diagnostics"].tap()
        app.buttons["section-Roaster"].tap()
        let fixture=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@","Synthetic dashboard preview")).firstMatch
        XCTAssertTrue(fixture.waitForExistence(timeout:5))
        for _ in 0..<4 {if fixture.isHittable {break};app.swipeUp()}
        XCTAssertTrue(app.staticTexts["Roast Command Center"].exists)
        XCTAssertTrue(fixture.exists)
        XCTAssertTrue(app.staticTexts["LAST RECORDED STATUS · NOT LIVE"].exists)
        capture(app,"Synthetic dashboard overview — not live")
        let expand=app.buttons["expandLiveGraph"]
        for _ in 0..<4 {if expand.isHittable {break};app.swipeUp()}
        XCTAssertTrue(expand.isHittable)
        expand.tap()
        XCTAssertTrue(app.buttons["Close expanded graph"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["Roast graph"].exists)
        XCTAssertTrue(app.staticTexts["Recorded · not live"].exists)
        XCTAssertTrue(app.staticTexts["Measured inlet & reported target · °F"].exists)
        XCTAssertTrue(app.staticTexts["473.0 °F"].exists)
        capture(app,"Expanded temperature chart — synthetic replay")
        app.buttons["Close expanded graph"].tap()
        let chart=app.staticTexts["Temperature profile"]
        for _ in 0..<6 {
            if chart.isHittable && app.staticTexts["Inlet rate of rise"].isHittable {break}
            app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.80)).press(forDuration:0.06,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.48)))
        }
        XCTAssertTrue(chart.exists)
        XCTAssertTrue(app.staticTexts["Inlet rate of rise"].exists)
        capture(app,"Synthetic measured-versus-target and RoR")
    }
    @MainActor func testTemperatureUnitsPersistAndUpdateSavedGraph() {
        let app=XCUIApplication()
        app.launchEnvironment["IKAWA_UI_TEST_ARCHIVE"]=UUID().uuidString
        app.launchEnvironment["IKAWA_UI_TEST_DASHBOARD"]="1"
        app.launch()
        let gear=app.buttons["Bluetooth Diagnostics"]
        gear.tap()
        let fahrenheit=app.buttons["temperatureUnit-F"], celsius=app.buttons["temperatureUnit-C"]
        XCTAssertTrue(fahrenheit.waitForExistence(timeout:5))
        XCTAssertTrue(fahrenheit.isSelected)
        celsius.tap()
        XCTAssertTrue(celsius.isSelected)
        app.buttons["Close diagnostics"].tap()
        app.buttons["section-Roaster"].tap()
        let expand=app.buttons["expandLiveGraph"]
        for _ in 0..<6 {if expand.isHittable {break};app.swipeUp()}
        expand.tap()
        XCTAssertTrue(app.staticTexts["Measured inlet & reported target · °C"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["245.0 °C"].exists)
        capture(app,"Saved roast in Celsius")
        app.buttons["Close expanded graph"].tap()
        app.terminate();app.launch()
        gear.tap()
        XCTAssertTrue(celsius.waitForExistence(timeout:5))
        XCTAssertTrue(celsius.isSelected)
        fahrenheit.tap()
        XCTAssertTrue(fahrenheit.isSelected)
        app.buttons["Close diagnostics"].tap()
        app.buttons["section-Roaster"].tap()
        for _ in 0..<6 {if expand.isHittable {break};app.swipeUp()}
        expand.tap()
        XCTAssertTrue(app.staticTexts["Measured inlet & reported target · °F"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["473.0 °F"].exists)
        capture(app,"Saved roast in Fahrenheit")
        app.buttons["Close expanded graph"].tap()
        app.buttons["section-Point Editor"].tap()
        let slider=app.sliders["inspectTimeSlider"]
        for _ in 0..<6 {if slider.isHittable {break};app.swipeUp()}
        XCTAssertTrue(slider.isHittable)
        slider.adjust(toNormalizedSliderPosition:0.11)
        let selected=app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@", "Selected point:")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout:5))
        let expectedPoints=["0.0s · 131.0°F","40.0s · 473.0°F","90.0s · 455.0°F","165.0s · 437.0°F","285.0s · 485.6°F","360.0s · 469.4°F"]
        XCTAssertTrue(expectedPoints.contains{selected.label.contains($0)},selected.label)
        let second=app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "473.0 °F")).firstMatch
        for _ in 0..<4 {if second.isHittable {break};app.swipeUp()}
        XCTAssertTrue(second.exists)
        capture(app,"Point Editor Fahrenheit readings")
    }
    @MainActor func testOfflineTemperatureDraftEditAndPersist() {
        let app=XCUIApplication()
        app.launchEnvironment["IKAWA_UI_TEST_ARCHIVE"]=UUID().uuidString
        app.launch()
        app.buttons["Bluetooth Diagnostics"].tap()
        app.buttons["temperatureUnit-F"].tap()
        app.buttons["Close diagnostics"].tap()
        app.buttons["section-Point Editor"].tap()
        let open=app.buttons["openTemperatureDraft"]
        for _ in 0..<7 {if open.isHittable {break};app.swipeUp()}
        XCTAssertTrue(open.isHittable);open.tap()
        XCTAssertTrue(app.staticTexts["DRAFT ONLY · NOT SENT TO ROASTER"].waitForExistence(timeout:5))
        let p=app.buttons["draftPoint-1"]
        for _ in 0..<5 {if p.isHittable {break};app.swipeUp()}
        p.tap()
        let field=app.textFields["draftTemperature"]
        for _ in 0..<6 {if field.isHittable {break};app.swipeUp()}
        XCTAssertTrue(field.isHittable)
        app.buttons["clearDraftTemperature"].tap()
        field.tap();field.typeText("482")
        XCTAssertEqual(field.value as? String,"482")
        if app.buttons["Done"].isHittable {app.buttons["Done"].tap()}
        let apply=app.buttons["applyDraftPoint"]
        for _ in 0..<4 {if apply.isHittable {break};app.swipeUp()}
        apply.tap()
        XCTAssertTrue(p.label.contains("482.0 °F"),p.label)
        XCTAssertFalse(app.buttons["addDraftPoint"].isEnabled)
        // Leave the edited point intact, remove a different interior point and replace it.
        let third=app.buttons["draftPoint-2"]
        for _ in 0..<5 {if third.isHittable {break};app.swipeDown()}
        XCTAssertTrue(third.isHittable);third.tap()
        let remove=app.buttons["removeDraftPoint"]
        for _ in 0..<5 {if remove.isHittable {break};app.swipeUp()}
        remove.tap()
        let add=app.buttons["addDraftPoint"]
        XCTAssertTrue(add.isEnabled)
        add.tap()
        XCTAssertFalse(add.isEnabled)
        let save=app.buttons["saveProfileDraft"]
        for _ in 0..<4 {if save.isHittable {break};app.swipeUp()}
        XCTAssertTrue(save.isHittable)
        capture(app,"Offline temperature draft editor")
        save.tap()
        XCTAssertTrue(open.waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["Local draft saved"].exists)
        // The original 40.0s point is still present at its original temperature.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@","473.0 °F")).firstMatch.exists)
        app.terminate();app.launch();app.buttons["section-Point Editor"].tap()
        for _ in 0..<7 {if open.isHittable {break};app.swipeUp()}
        XCTAssertTrue(open.label.contains("saved temperature draft"))
        open.tap()
        XCTAssertTrue(app.staticTexts["DRAFT ONLY · NOT SENT TO ROASTER"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["6/6 points · °F"].exists)
        XCTAssertTrue(app.buttons["draftPoint-1"].label.contains("482.0 °F"))
        capture(app,"Saved draft curve compared with original")
        app.buttons["Cancel"].tap()
    }
    @MainActor func testKeepAwakeSettingPersists() {
        let app=XCUIApplication()
        app.launchEnvironment["IKAWA_UI_TEST_ARCHIVE"]=UUID().uuidString
        app.launch()
        app.buttons["Bluetooth Diagnostics"].tap()
        let toggle=app.switches["keepScreenAwake"]
        XCTAssertTrue(toggle.waitForExistence(timeout:5))
        let original=toggle.value as? String
        toggle.tap()
        XCTAssertNotEqual(toggle.value as? String,original)
        let changed=toggle.value as? String
        app.terminate();app.launch()
        app.buttons["Bluetooth Diagnostics"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout:5))
        XCTAssertEqual(toggle.value as? String,changed)
        toggle.tap()
        XCTAssertEqual(toggle.value as? String,original)
    }
    @MainActor func testAppearanceLightDarkAndPersistence() {
        let app=XCUIApplication()
        app.launchEnvironment["IKAWA_UI_TEST_ARCHIVE"]=UUID().uuidString
        app.launch()
        let gear=app.buttons["Bluetooth Diagnostics"]
        XCTAssertTrue(gear.waitForExistence(timeout:5))
        gear.tap()
        let light=app.buttons["appearance-Light"],dark=app.buttons["appearance-Dark"],system=app.buttons["appearance-System"]
        XCTAssertTrue(light.waitForExistence(timeout:5))
        XCTAssertTrue(system.exists)
        light.tap()
        capture(app,"Light appearance settings")
        app.buttons["Close diagnostics"].tap()
        capture(app,"Creamy Latte library")
        gear.tap();dark.tap()
        capture(app,"Dark appearance settings")
        app.buttons["Close diagnostics"].tap()
        capture(app,"Dark library")
        app.buttons["section-Point Editor"].tap()
        XCTAssertTrue(app.staticTexts["Recipe setpoints"].exists)
        capture(app,"Dark native charts")
        app.buttons["section-Roaster"].tap()
        XCTAssertTrue(app.staticTexts["Direct Bluetooth"].exists)
        capture(app,"Dark offline roaster")
        app.terminate();app.launch()
        gear.tap()
        XCTAssertTrue(dark.waitForExistence(timeout:5))
        XCTAssertTrue(dark.isSelected)
        light.tap()
        XCTAssertTrue(light.isSelected)
        app.buttons["Close diagnostics"].tap()
        app.buttons["section-Point Editor"].tap()
        capture(app,"Light native charts")
        app.buttons["section-Roaster"].tap()
        capture(app,"Light offline roaster")
    }
    @MainActor func testCatalogProvenanceBatchSearchAndReadOnlyViewer() {
        let app=XCUIApplication()
        app.launchEnvironment["IKAWA_UI_TEST_ARCHIVE"]=UUID().uuidString
        app.launch()
        XCTAssertTrue(app.staticTexts["Local Profile Library"].waitForExistence(timeout:8))
        let count=app.staticTexts["profileCount"]
        XCTAssertTrue(count.exists)
        XCTAssertEqual(count.label,"4 of 4 catalog entries")
        capture(app,"Catalog initial")
        let fifty=app.buttons["batch50"]
        if !fifty.isHittable {app.swipeUp()}
        fifty.tap()
        XCTAssertEqual(count.label,"2 of 4 catalog entries")
        XCTAssertTrue(app.buttons["profile-demo-washed"].exists)
        XCTAssertTrue(app.buttons["profile-demo-filter"].exists)
        XCTAssertFalse(app.buttons["profile-example-100"].exists)
        XCTAssertTrue(app.buttons["profile-demo-washed"].label.contains("Illustrative sample"))
        let sample=app.buttons["profile-demo-washed"]
        if !sample.isHittable {app.swipeUp()}
        sample.tap()
        let open=app.buttons["open-demo-washed"]
        if !open.isHittable {app.swipeUp()}
        XCTAssertTrue(open.isHittable)
        capture(app,"50g sample and compatibility")
        open.tap()
        XCTAssertTrue(app.staticTexts["viewerProfileName"].waitForExistence(timeout:5))
        XCTAssertEqual(app.staticTexts["viewerProfileName"].label,"Washed Light Espresso")
        XCTAssertTrue(app.staticTexts["Sample batch label only; compatibility has not been verified."].exists)
        capture(app,"Read-only sample viewer")
        app.buttons["section-Library"].tap()
        let hundred=app.buttons["batch100"]
        if !hundred.isHittable {app.swipeDown()}
        hundred.tap()
        XCTAssertEqual(count.label,"2 of 4 catalog entries")
        let history=app.buttons["profile-example-100"]
        XCTAssertTrue(history.exists)
        XCTAssertTrue(history.label.contains("Illustrative sample"))
        XCTAssertFalse(app.buttons["profile-demo-washed"].exists)
        capture(app,"100g filtered illustrative example")
        let search=app.textFields["profileSearch"]
        if !search.isHittable {app.swipeDown()}
        search.tap()
        search.typeText("nonexistent profile\n")
        XCTAssertTrue(app.staticTexts["No matching profiles"].waitForExistence(timeout:5))
        app.buttons["resetProfileFilters"].tap()
        XCTAssertEqual(count.label,"4 of 4 catalog entries")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.buttons["section-Roaster"].tap()
        XCTAssertTrue(app.staticTexts["Direct Bluetooth"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["Offline"].exists)
        XCTAssertTrue(app.buttons["Find Roaster"].exists)
        XCTAssertFalse(app.buttons["Start Monitoring"].exists)
        XCTAssertFalse(app.buttons["Start roast"].exists)
        capture(app,"Offline machine screen")
        // Diagnostics may be opened without initializing Bluetooth. Never press Find/Connect.
        app.buttons["Bluetooth Diagnostics"].tap()
        XCTAssertTrue(app.staticTexts["Bluetooth Diagnostics"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["No live diagnostic events yet."].exists)
    }
    @MainActor func testOfflineImportChartAndManualTastingPersists() {
        let app=XCUIApplication()
        app.launchEnvironment["IKAWA_UI_TEST_ARCHIVE"]=UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["importProfileLink"].waitForExistence(timeout:8))
        app.buttons["importProfileLink"].tap()
        let text=app.textViews["importProfileLinkText"]
        XCTAssertTrue(text.waitForExistence(timeout:5))
        text.tap()
        text.typeText("https://share.ikawa.support/profile_home/?CAESEAABAgMEBQYHCAkKCwwNDg8aFVN5bnRoZXRpYyB0ZXN0IGNvZmZlZSIFCAAQ9AMiBgjoBxC0ECoFCAAQyAEqBgjoBxC0AQ==")
        let confirm=app.buttons["importProfileConfirm"]
        if !confirm.isHittable {app.swipeUp()}
        confirm.tap()
        XCTAssertTrue(app.staticTexts["profileCount"].waitForExistence(timeout:5))
        XCTAssertEqual(app.staticTexts["profileCount"].label,"5 of 5 catalog entries")
        let imported=app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Imported original profile")).firstMatch
        XCTAssertTrue(imported.exists)
        XCTAssertTrue(imported.label.contains("Batch unknown"))
        if !imported.isHittable {app.swipeUp()}
        imported.tap()
        XCTAssertTrue(app.staticTexts["Original share format has no verified capacity."].exists)
        capture(app,"Imported original profile")
        let open=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "open-saved:")).firstMatch
        if !open.isHittable {app.swipeUp()}
        open.tap()
        XCTAssertEqual(app.staticTexts["viewerProfileName"].label,"Synthetic test coffee")
        XCTAssertTrue(app.staticTexts["Recipe setpoints"].exists)
        let chart=app.descendants(matching:.any)["temperatureChart"].firstMatch
        XCTAssertTrue(chart.exists)
        let slider=app.sliders["inspectTimeSlider"]
        if !slider.isHittable {app.swipeUp()}
        XCTAssertTrue(slider.isHittable)
        slider.adjust(toNormalizedSliderPosition:0.6)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@", "Selected point:")).firstMatch.waitForExistence(timeout:5))
        capture(app,"Native interactive profile chart")
        app.buttons["section-RoR / Burner Lab"].tap()
        let picker=app.buttons["compareProfilePicker"]
        XCTAssertTrue(picker.waitForExistence(timeout:5))
        picker.tap()
        app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Six-point editor example")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Comparison is visual only; it does not establish batch or machine compatibility."].exists)
        capture(app,"Visual recipe comparison")
        app.buttons["section-Library"].tap()
        let logs=app.buttons["Roast Logs (0)"]
        if !logs.isHittable {app.swipeDown()}
        logs.tap()
        app.buttons["addTastingRecord"].tap()
        let coffee=app.textFields["tastingCoffee"]
        XCTAssertTrue(coffee.waitForExistence(timeout:5))
        coffee.tap();coffee.typeText("Offline tasting")
        let notes=app.textViews["tastingNotes"]
        if !notes.isHittable {app.swipeUp()}
        notes.tap();notes.typeText("Manual test notes")
        let save=app.buttons["saveTastingRecord"]
        if !save.isHittable {app.swipeUp()}
        save.tap()
        XCTAssertTrue(app.staticTexts["Offline tasting"].waitForExistence(timeout:5))
        capture(app,"Manual tasting record")
        app.terminate();app.launch()
        XCTAssertEqual(app.staticTexts["profileCount"].label,"5 of 5 catalog entries")
        let history=app.buttons["Roast Logs (1)"]
        if !history.isHittable {app.swipeUp()}
        history.tap()
        XCTAssertTrue(app.staticTexts["Offline tasting"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["Manual test notes"].exists)
    }
    @MainActor private func capture(_ app:XCUIApplication,_ name:String) {
        let att=XCTAttachment(screenshot:app.screenshot());att.name=name;att.lifetime = .keepAlways;add(att)
    }
}
