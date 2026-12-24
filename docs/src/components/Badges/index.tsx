import type { JSX } from 'react';
import styles from './styles.module.css';

interface BadgeItem {
  readonly altTag: string;
  readonly imgUrl: string;
  readonly url?: string;
}

const Badge = ({ altTag, imgUrl, url }: BadgeItem): JSX.Element => {
    const image = <img src={imgUrl} alt={altTag} />;
    if (url === undefined) {
      return <div className={styles.badge}>{image}</div>;
    }
    return (
      <div className={styles.badge}>
        <a href={url}>{image}</a>
      </div>
    );
  },
  BadgeList: BadgeItem[] = [
    {
      altTag: 'Made with Lua',
      imgUrl: 'https://img.shields.io/badge/Made%20with%20Lua-blueviolet.svg?style=for-the-badge&logo=lua',
    },
    {
      altTag: 'GitHub release (latest by date)',
      imgUrl: 'https://img.shields.io/github/v/release/mistweaverco/kulala.nvim?style=for-the-badge',
      url: 'https://github.com/mistweaverco/kulala.nvim/releases/latest',
    },
    {
      altTag: 'Discord',
      imgUrl: 'https://img.shields.io/badge/discord-join-7289da?style=for-the-badge&logo=discord',
      url: 'https://discord.gg/QyVQmfY4Rt',
    },
  ],
  Badges = (): JSX.Element => (
    <section className={styles.badges}>
      <div className="container">
        <div className="text--center padding-horiz--md">
          {BadgeList.map((props, idx) => (
            <Badge key={idx} {...props} />
          ))}
        </div>
      </div>
    </section>
  );

export { Badges };
