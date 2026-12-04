export async function openServerForm(page) {
  const connect = page.getByRole('button', { name: 'Подключить сервер', exact: true })
  const settings = page.getByRole('button', { name: 'Настройки', exact: true })
  await connect.or(settings).first().waitFor()
  if (!await connect.isVisible()) {
    await settings.click()
    await page.getByRole('tab', { name: 'Сервер', exact: true }).click()
  }
  await connect.click()
}
